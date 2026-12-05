/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;
using Belfalas.Engines.Web;

namespace Belfalas.Engines.Beamer {

    public class BeamerStudioView : Gtk.Box {
        private Gtk.Paned paned;
        private Adw.Banner untrusted_banner;
        private Adw.Banner error_banner;
        private Gtk.Button compile_btn;
        private Gtk.ToggleButton engine_badge_btn;
        private Gtk.MenuButton insert_btn;
        private Gtk.Popover insert_popover;

        private GtkSource.Buffer tex_buffer;
        private GtkSource.View tex_view;
        private GtkSource.SearchSettings? tex_search_settings = null;
        private GtkSource.SearchContext? tex_search_ctx = null;
        private Gtk.ScrolledWindow diag_scroller;
        private Gtk.ListBox diag_list;
        private Gtk.ScrolledWindow log_scroller;
        private Gtk.TextView log_view;

        private BeamerPreviewView preview_view;
        private BeamerCompiler compiler;
        private SourceBufferUndoContext undo_context;
        private Presentation? presentation = null;
        private GLib.Cancellable? compile_cancellable = null;
        private uint auto_compile_timeout_id = 0;
        private bool loading_buffer = false;
        private ulong dark_notify_id = 0;
        private bool is_disposed = false;

        public signal void deck_modified ();

        public BeamerStudioView () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        construct {
            hexpand = true;
            vexpand = true;

            compiler = new BeamerCompiler ();
            undo_context = new SourceBufferUndoContext ();

            paned = new Gtk.Paned (Gtk.Orientation.HORIZONTAL);
            paned.hexpand = true;
            paned.vexpand = true;
            paned.wide_handle = true;
            paned.position = 500;
            append (paned);

            // Left pane
            var left_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            left_box.hexpand = true;
            left_box.vexpand = true;

            untrusted_banner = new Adw.Banner ("External Beamer deck — auto-compile disabled for safety.");
            untrusted_banner.button_label = "Compile";
            untrusted_banner.button_clicked.connect (() => {
                if (presentation != null && presentation.beamer_deck != null) {
                    presentation.beamer_deck.trusted_for_autocompile = true;
                    untrusted_banner.revealed = false;
                    compile_now ();
                }
            });
            left_box.append (untrusted_banner);

            error_banner = new Adw.Banner ("");
            error_banner.revealed = false;
            left_box.append (error_banner);

            // Toolbar
            var toolbar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            toolbar.margin_start = 8;
            toolbar.margin_end = 8;
            toolbar.margin_top = 6;
            toolbar.margin_bottom = 6;

            insert_btn = new Gtk.MenuButton ();
            insert_btn.label = "+ Insert";
            insert_btn.add_css_class ("flat");
            insert_popover = new Gtk.Popover ();
            insert_popover.show.connect (populate_insert_popover);
            populate_insert_popover ();
            insert_btn.popover = insert_popover;

            engine_badge_btn = new Gtk.ToggleButton.with_label (
                BeamerCompiler.find_pdflatex () != null ? "pdflatex" : "Built-in Preview"
            );
            engine_badge_btn.add_css_class ("flat");
            engine_badge_btn.add_css_class ("caption");
            engine_badge_btn.tooltip_text = "Toggle raw compile log";
            engine_badge_btn.hexpand = true;
            engine_badge_btn.halign = Gtk.Align.END;
            engine_badge_btn.toggled.connect (() => {
                log_scroller.visible = engine_badge_btn.active;
            });

            compile_btn = new Gtk.Button.with_label ("Compile");
            compile_btn.add_css_class ("suggested-action");
            compile_btn.clicked.connect (() => {
                if (presentation != null && presentation.beamer_deck != null) {
                    presentation.beamer_deck.trusted_for_autocompile = true;
                    untrusted_banner.revealed = false;
                }
                compile_now ();
            });

            toolbar.append (insert_btn);
            toolbar.append (engine_badge_btn);
            toolbar.append (compile_btn);
            left_box.append (toolbar);
            left_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            // Source editor
            var lang_mgr = GtkSource.LanguageManager.get_default ();
            var tex_lang = lang_mgr.get_language ("latex");
            tex_buffer = (tex_lang != null)
                ? new GtkSource.Buffer.with_language (tex_lang)
                : new GtkSource.Buffer (null);
            undo_context.buffer = tex_buffer;

            tex_view = new GtkSource.View.with_buffer (tex_buffer);
            tex_view.show_line_numbers = true;
            tex_view.tab_width = 2;
            tex_view.insert_spaces_instead_of_tabs = true;
            tex_view.auto_indent = true;
            tex_view.monospace = true;
            tex_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            tex_view.top_margin = 10;
            tex_view.bottom_margin = 10;
            tex_view.left_margin = 10;
            tex_view.right_margin = 10;

            var scroller = new Gtk.ScrolledWindow ();
            scroller.hexpand = true;
            scroller.vexpand = true;
            scroller.set_child (tex_view);
            left_box.append (scroller);

            // Diagnostics list
            diag_list = new Gtk.ListBox ();
            diag_list.selection_mode = Gtk.SelectionMode.NONE;
            diag_list.add_css_class ("boxed-list");
            diag_list.row_activated.connect ((row) => {
                int line = row.get_data<int> ("diag-line");
                if (line > 0) {
                    jump_to_line (line);
                }
            });

            diag_scroller = new Gtk.ScrolledWindow ();
            diag_scroller.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            diag_scroller.max_content_height = 140;
            diag_scroller.propagate_natural_height = true;
            diag_scroller.visible = false;
            diag_scroller.set_child (diag_list);
            left_box.append (diag_scroller);

            // Raw compile log drawer
            log_view = new Gtk.TextView ();
            log_view.editable = false;
            log_view.cursor_visible = false;
            log_view.monospace = true;
            log_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            log_view.top_margin = 6;
            log_view.bottom_margin = 6;
            log_view.left_margin = 8;
            log_view.right_margin = 8;

            log_scroller = new Gtk.ScrolledWindow ();
            log_scroller.set_policy (Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
            log_scroller.max_content_height = 160;
            log_scroller.propagate_natural_height = true;
            log_scroller.visible = false;
            log_scroller.set_child (log_view);
            left_box.append (log_scroller);

            paned.start_child = left_box;

            // Right pane: PDF preview
            preview_view = new BeamerPreviewView ();
            paned.end_child = preview_view;

            // Sync scheme with Adw.StyleManager.dark
            var style_mgr = Adw.StyleManager.get_default ();
            apply_color_scheme (style_mgr.dark);
            dark_notify_id = style_mgr.notify["dark"].connect (() => {
                apply_color_scheme (style_mgr.dark);
            });

            tex_buffer.changed.connect (() => {
                on_buffer_changed ();
            });
        }

        private void populate_insert_popover () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            box.margin_top = 4;
            box.margin_bottom = 4;
            box.margin_start = 4;
            box.margin_end = 4;

            add_snippet_button (box, "Frame",
                "\n\\begin{frame}{Slide Title}\n  \\begin{itemize}\n    \\item First point\n    \\item Second point\n  \\end{itemize}\n\\end{frame}\n");
            add_snippet_button (box, "Two Columns",
                "\n\\begin{columns}[T]\n  \\begin{column}{0.48\\textwidth}\n    Left column\n  \\end{column}\n  \\begin{column}{0.48\\textwidth}\n    Right column\n  \\end{column}\n\\end{columns}\n");
            add_snippet_button (box, "Alert Block",
                "\n\\begin{alertblock}{Important}\n  Key takeaway here.\n\\end{alertblock}\n");
            add_snippet_button (box, "Equation",
                "\n\\begin{equation}\n  E = mc^2\n\\end{equation}\n");

            bool added_asset_fig = false;
            if (presentation != null) {
                var assets_list = presentation.assets.list_all ();
                if (assets_list.size > 0) {
                    var sorted = new Gee.ArrayList<AssetEntry> ();
                    sorted.add_all (assets_list);
                    sorted.sort ((a, b) => strcmp (a.filename, b.filename));
                    foreach (var entry in sorted) {
                        add_snippet_button (box, "Figure: " + entry.filename,
                            "\n\\begin{figure}\n  \\centering\n  \\includegraphics[width=0.8\\textwidth]{assets/%s}\n  \\caption{Caption}\n\\end{figure}\n".printf (entry.filename));
                    }
                    added_asset_fig = true;
                }
            }
            if (!added_asset_fig) {
                add_snippet_button (box, "Figure",
                    "\n\\begin{figure}\n  \\centering\n  \\includegraphics[width=0.8\\textwidth]{assets/image.png}\n  \\caption{Caption}\n\\end{figure}\n");
            }

            add_snippet_button (box, "Pause", "\\pause\n");

            insert_popover.set_child (box);
        }

        private void add_snippet_button (Gtk.Box box, string label, string snippet) {
            var btn = new Gtk.Button.with_label (label);
            btn.add_css_class ("flat");
            btn.halign = Gtk.Align.FILL;
            btn.clicked.connect (() => {
                insert_popover.popdown ();
                tex_buffer.insert_at_cursor (snippet, -1);
                tex_view.grab_focus ();
            });
            box.append (btn);
        }

        private void apply_color_scheme (bool dark) {
            var scheme_mgr = GtkSource.StyleSchemeManager.get_default ();
            var scheme = scheme_mgr.get_scheme (dark ? "Adwaita-dark" : "Adwaita");
            if (scheme == null) {
                scheme = scheme_mgr.get_scheme (dark ? "oblivion" : "classic");
            }
            if (scheme != null) {
                tex_buffer.style_scheme = scheme;
            }
        }

        public void set_presentation (Presentation? pres) {
            this.presentation = pres;
            cancel_pending_compile ();
            clear_diagnostics ();
            error_banner.revealed = false;
            log_view.buffer.text = "";
            engine_badge_btn.active = false;
            log_scroller.visible = false;

            loading_buffer = true;
            if (pres != null) {
                if (pres.beamer_deck == null) {
                    pres.beamer_deck = new BeamerDeckModel ();
                }
                tex_buffer.begin_irreversible_action ();
                tex_buffer.text = pres.beamer_deck.tex_source;
                tex_buffer.end_irreversible_action ();

                untrusted_banner.revealed = !pres.beamer_deck.trusted_for_autocompile;
                preview_view.load_pdf_bytes (pres.beamer_deck.cached_pdf_bytes);
                preview_view.show_page (pres.current_slide_index);
            } else {
                tex_buffer.text = "";
                untrusted_banner.revealed = false;
                preview_view.load_pdf_bytes (null);
            }
            loading_buffer = false;
        }

        public IUndoContext get_undo_context () {
            return undo_context;
        }

        public BeamerPreviewView get_preview_view () {
            return preview_view;
        }

        public void show_page (int idx) {
            preview_view.show_page (idx);
        }

        public void compile_now () {
            if (presentation == null || presentation.beamer_deck == null) return;

            if (compile_cancellable != null) {
                compile_cancellable.cancel ();
            }
            compile_cancellable = new GLib.Cancellable ();
            var cancellable = compile_cancellable;
            compile_btn.sensitive = false;

            compiler.compile_async.begin (presentation, cancellable, (obj, res) => {
                var result = compiler.compile_async.end (res);
                if (is_disposed || cancellable.is_cancelled ()) return;

                compile_btn.sensitive = true;
                log_view.buffer.text = result.log_text;
                if (result.log_text.contains ("built-in Belfalas Beamer PDF engine")) {
                    engine_badge_btn.label = "Built-in Preview";
                } else if (BeamerCompiler.find_pdflatex () != null) {
                    engine_badge_btn.label = "pdflatex";
                } else {
                    engine_badge_btn.label = "Built-in Preview";
                }
                update_diagnostics (result.diagnostics);

                if (result.success && result.pdf_bytes != null) {
                    error_banner.revealed = false;
                    presentation.beamer_deck.cached_pdf_bytes = result.pdf_bytes;
                    preview_view.load_pdf_bytes (result.pdf_bytes);
                } else {
                    error_banner.title = result.error_summary;
                    error_banner.revealed = true;
                }
            });
        }

        private void on_buffer_changed () {
            if (loading_buffer || presentation == null || presentation.beamer_deck == null) return;
            presentation.beamer_deck.tex_source = tex_buffer.text;
            deck_modified ();

            if (!presentation.beamer_deck.trusted_for_autocompile) return;
            if (!Belfalas.Services.Settings.get_default ().beamer_auto_compile) return;

            if (auto_compile_timeout_id != 0) {
                GLib.Source.remove (auto_compile_timeout_id);
            }
            auto_compile_timeout_id = GLib.Timeout.add (700, () => {
                auto_compile_timeout_id = 0;
                compile_now ();
                return GLib.Source.REMOVE;
            });
        }

        private void clear_diagnostics () {
            unowned Gtk.Widget? child = diag_list.get_first_child ();
            while (child != null) {
                unowned Gtk.Widget? next = child.get_next_sibling ();
                diag_list.remove (child);
                child = next;
            }
            diag_scroller.visible = false;
        }

        private void update_diagnostics (Gee.ArrayList<CompileDiagnostic> diagnostics) {
            clear_diagnostics ();
            if (diagnostics.size == 0) return;

            foreach (var d in diagnostics) {
                var row = new Gtk.ListBoxRow ();
                row.set_data<int> ("diag-line", d.line);

                var hbox = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                hbox.margin_top = 4;
                hbox.margin_bottom = 4;
                hbox.margin_start = 8;
                hbox.margin_end = 8;

                string badge_text = (d.severity == DiagnosticSeverity.ERROR) ? "ERROR" : "WARN";
                var badge = new Gtk.Label (badge_text);
                badge.add_css_class (d.severity == DiagnosticSeverity.ERROR ? "error" : "warning");

                string loc = (d.line > 0) ? "%s:%d".printf (d.file, d.line) : d.file;
                var msg_lbl = new Gtk.Label ("%s — %s".printf (loc, d.message));
                msg_lbl.xalign = 0.0f;
                msg_lbl.ellipsize = Pango.EllipsizeMode.END;
                msg_lbl.hexpand = true;

                hbox.append (badge);
                hbox.append (msg_lbl);
                row.set_child (hbox);
                diag_list.append (row);
            }
            diag_scroller.visible = true;
        }

        private void jump_to_line (int line) {
            Gtk.TextIter iter;
            tex_buffer.get_iter_at_line (out iter, (line - 1).clamp (0, tex_buffer.get_line_count () - 1));
            tex_buffer.place_cursor (iter);
            tex_view.scroll_to_iter (iter, 0.2, true, 0.0, 0.5);
            tex_view.grab_focus ();
        }

        public void insert_text_at_cursor (string text) {
            if (tex_buffer == null) return;
            tex_buffer.begin_user_action ();
            tex_buffer.insert_at_cursor (text, -1);
            tex_buffer.end_user_action ();
        }

        private void ensure_search_ctx () {
            if (tex_search_settings == null) {
                tex_search_settings = new GtkSource.SearchSettings ();
                tex_search_settings.wrap_around = true;
                tex_search_ctx = new GtkSource.SearchContext (tex_buffer, tex_search_settings);
                tex_search_ctx.highlight = true;
            }
        }

        public int find_text (string query, bool forward = true) {
            ensure_search_ctx ();
            tex_search_settings.search_text = (query != "") ? query : null;
            if (query == "") return 0;

            Gtk.TextIter start, end, cursor, mstart, mend;
            bool wrapped;
            tex_buffer.get_iter_at_mark (out cursor, tex_buffer.get_insert ());
            if (!forward) {
                if (tex_buffer.get_selection_bounds (out start, out end)) cursor = start;
                if (tex_search_ctx.backward (cursor, out mstart, out mend, out wrapped)) {
                    tex_buffer.select_range (mstart, mend);
                    tex_view.scroll_to_iter (mstart, 0.2, false, 0.0, 0.5);
                }
            } else {
                if (tex_buffer.get_selection_bounds (out start, out end)) cursor = end;
                if (tex_search_ctx.forward (cursor, out mstart, out mend, out wrapped)) {
                    tex_buffer.select_range (mstart, mend);
                    tex_view.scroll_to_iter (mstart, 0.2, false, 0.0, 0.5);
                }
            }
            return tex_search_ctx.get_occurrences_count ();
        }

        public bool replace_current (string query, string replacement) {
            ensure_search_ctx ();
            tex_search_settings.search_text = (query != "") ? query : null;
            if (query == "") return false;
            Gtk.TextIter start, end;
            if (!tex_buffer.get_selection_bounds (out start, out end)) {
                find_text (query, true);
                if (!tex_buffer.get_selection_bounds (out start, out end)) return false;
            }
            try {
                bool replaced = tex_search_ctx.replace (start, end, replacement, -1);
                if (replaced) find_text (query, true);
                return replaced;
            } catch (GLib.Error e) {
                return false;
            }
        }

        public int replace_all (string query, string replacement) {
            ensure_search_ctx ();
            tex_search_settings.search_text = (query != "") ? query : null;
            if (query == "") return 0;
            try {
                return (int) tex_search_ctx.replace_all (replacement, -1);
            } catch (GLib.Error e) {
                return 0;
            }
        }

        public void clear_search () {
            if (tex_search_settings != null) tex_search_settings.search_text = null;
        }

        private void cancel_pending_compile () {
            if (auto_compile_timeout_id != 0) {
                GLib.Source.remove (auto_compile_timeout_id);
                auto_compile_timeout_id = 0;
            }
            if (compile_cancellable != null) {
                compile_cancellable.cancel ();
                compile_cancellable = null;
            }
        }

        public override void dispose () {
            is_disposed = true;
            cancel_pending_compile ();
            if (dark_notify_id != 0) {
                Adw.StyleManager.get_default ().disconnect (dark_notify_id);
                dark_notify_id = 0;
            }
            compiler.cleanup ();
            base.dispose ();
        }
    }
}
