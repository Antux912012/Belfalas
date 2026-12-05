/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Web {

    public class WebStudioView : Gtk.Box {
        private Gtk.Paned paned;
        private Gtk.Stack editor_stack;
        private Gtk.ToggleButton md_tab_btn;
        private Gtk.ToggleButton css_tab_btn;
        private Gtk.Label slide_indicator_label;

        private GtkSource.Buffer md_buffer;
        private GtkSource.Buffer css_buffer;
        private GtkSource.View md_view;
        private GtkSource.View css_view;
        private GtkSource.SearchSettings md_search_settings;
        private GtkSource.SearchContext md_search_ctx;
        private GtkSource.SearchContext css_search_ctx;

        private WebPreviewView preview_view;
        private SourceBufferUndoContext undo_context;
        private Presentation? presentation = null;
        private bool loading_buffers = false;
        private uint refresh_timeout_id = 0;
        private int current_slide_idx = 0;
        private ulong dark_notify_id = 0;
        private ulong cursor_notify_id = 0;
        private ulong md_changed_id = 0;
        private ulong css_changed_id = 0;
        private ulong elrond_updated_id = 0;

        public signal void deck_modified ();

        public WebStudioView () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        construct {
            hexpand = true;
            vexpand = true;

            undo_context = new SourceBufferUndoContext ();

            paned = new Gtk.Paned (Gtk.Orientation.HORIZONTAL);
            paned.hexpand = true;
            paned.vexpand = true;
            paned.wide_handle = true;
            paned.position = 480;
            append (paned);

            // Left pane: tabs + source views
            var left_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            left_box.hexpand = true;
            left_box.vexpand = true;

            var tab_bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            tab_bar.margin_start = 8;
            tab_bar.margin_end = 8;
            tab_bar.margin_top = 6;
            tab_bar.margin_bottom = 6;

            md_tab_btn = new Gtk.ToggleButton.with_label ("Slides.md");
            md_tab_btn.active = true;
            md_tab_btn.add_css_class ("flat");

            css_tab_btn = new Gtk.ToggleButton.with_label ("Theme.css");
            css_tab_btn.group = md_tab_btn;
            css_tab_btn.add_css_class ("flat");

            slide_indicator_label = new Gtk.Label ("Slide 1 / 1");
            slide_indicator_label.add_css_class ("dim-label");
            slide_indicator_label.add_css_class ("caption");
            slide_indicator_label.add_css_class ("numeric");
            slide_indicator_label.hexpand = true;
            slide_indicator_label.halign = Gtk.Align.END;
            slide_indicator_label.margin_end = 4;

            tab_bar.append (md_tab_btn);
            tab_bar.append (css_tab_btn);
            tab_bar.append (slide_indicator_label);
            left_box.append (tab_bar);
            left_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            editor_stack = new Gtk.Stack ();
            editor_stack.hexpand = true;
            editor_stack.vexpand = true;

            var lang_mgr = GtkSource.LanguageManager.get_default ();
            md_buffer = create_source_buffer (lang_mgr, "markdown");
            css_buffer = create_source_buffer (lang_mgr, "css");

            md_view = create_source_view (md_buffer);
            css_view = create_source_view (css_buffer);

            md_search_settings = new GtkSource.SearchSettings ();
            md_search_settings.wrap_around = true;
            md_search_ctx = new GtkSource.SearchContext (md_buffer, md_search_settings);
            md_search_ctx.highlight = true;
            css_search_ctx = new GtkSource.SearchContext (css_buffer, md_search_settings);
            css_search_ctx.highlight = true;

            editor_stack.add_named (wrap_scroller (md_view), "md");
            editor_stack.add_named (wrap_scroller (css_view), "css");

            left_box.append (editor_stack);
            paned.start_child = left_box;

            // Right pane: WebPreviewView
            preview_view = new WebPreviewView ();
            paned.end_child = preview_view;

            // Tab switching
            md_tab_btn.toggled.connect (() => {
                if (md_tab_btn.active) {
                    editor_stack.visible_child_name = "md";
                    undo_context.buffer = md_buffer;
                }
            });
            css_tab_btn.toggled.connect (() => {
                if (css_tab_btn.active) {
                    editor_stack.visible_child_name = "css";
                    undo_context.buffer = css_buffer;
                }
            });

            undo_context.buffer = md_buffer;

            // Sync scheme with Adw.StyleManager.dark
            var style_mgr = Adw.StyleManager.get_default ();
            apply_color_scheme (style_mgr.dark);
            dark_notify_id = style_mgr.notify["dark"].connect (() => {
                apply_color_scheme (style_mgr.dark);
            });

            // Buffer change & cursor position handlers
            md_changed_id = md_buffer.changed.connect (() => {
                update_slide_indicator ();
                on_buffer_changed ();
            });
            css_changed_id = css_buffer.changed.connect (() => on_buffer_changed ());
            cursor_notify_id = md_buffer.notify["cursor-position"].connect (() => {
                update_slide_indicator ();
            });

            elrond_updated_id = ElrondAiService.get_default ().deck_content_updated.connect ((pres) => {
                if (this.presentation != null && this.presentation == pres && pres.engine == EngineKind.WEB_MARKDOWN) {
                    set_presentation (pres);
                }
            });
        }

        private static GtkSource.Buffer create_source_buffer (GtkSource.LanguageManager lang_mgr, string lang_id) {
            var lang = lang_mgr.get_language (lang_id);
            return (lang != null) ? new GtkSource.Buffer.with_language (lang) : new GtkSource.Buffer (null);
        }

        private GtkSource.View create_source_view (GtkSource.Buffer buffer) {
            var view = new GtkSource.View.with_buffer (buffer);
            view.show_line_numbers = true;
            view.tab_width = 2;
            view.insert_spaces_instead_of_tabs = true;
            view.auto_indent = true;
            view.monospace = true;
            view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            view.top_margin = 10;
            view.bottom_margin = 10;
            view.left_margin = 10;
            view.right_margin = 10;
            return view;
        }

        private Gtk.ScrolledWindow wrap_scroller (Gtk.Widget child) {
            var scroller = new Gtk.ScrolledWindow ();
            scroller.hexpand = true;
            scroller.vexpand = true;
            scroller.set_child (child);
            return scroller;
        }

        private void apply_color_scheme (bool dark) {
            var scheme_mgr = GtkSource.StyleSchemeManager.get_default ();
            var scheme = scheme_mgr.get_scheme (dark ? "Adwaita-dark" : "Adwaita");
            if (scheme == null) {
                scheme = scheme_mgr.get_scheme (dark ? "oblivion" : "classic");
            }
            if (scheme != null) {
                md_buffer.style_scheme = scheme;
                css_buffer.style_scheme = scheme;
            }
        }

        private void update_slide_indicator () {
            if (slide_indicator_label == null || md_buffer == null) return;

            string text = md_buffer.text;
            var slides = MarkdownRenderer.split_slides (text);
            int total = (slides.size > 0) ? slides.size : 1;

            Gtk.TextIter iter;
            md_buffer.get_iter_at_offset (out iter, md_buffer.cursor_position);
            int cursor_line = iter.get_line ();

            string[] lines = text.split ("\n");
            int line_idx = 0;
            int slide_idx = 0;

            // Check for leading YAML frontmatter matching MarkdownRenderer.split_slides
            int start = 0;
            while (start < lines.length && lines[start].strip ().length == 0) {
                start++;
            }
            if (start < lines.length && lines[start].strip () == "---") {
                int end_idx = -1;
                for (int i = start + 1; i < lines.length; i++) {
                    string t = lines[i].strip ();
                    if (t == "---" || t == "...") {
                        end_idx = i;
                        break;
                    }
                }
                if (end_idx >= 0) {
                    if (cursor_line <= end_idx) {
                        slide_idx = 0;
                        line_idx = lines.length; // done
                    } else {
                        // Check if frontmatter produced a title slide (total > slides-after-frontmatter)
                        bool has_title_slide = false;
                        for (int i = start + 1; i < end_idx; i++) {
                            string k = lines[i].strip ().down ();
                            if (k.has_prefix ("title:") || k.has_prefix ("subtitle:") ||
                                k.has_prefix ("author:") || k.has_prefix ("date:")) {
                                has_title_slide = true;
                                break;
                            }
                        }
                        if (has_title_slide) {
                            slide_idx = 1;
                        }
                        line_idx = end_idx + 1;
                        while (line_idx < lines.length && lines[line_idx].strip ().length == 0) {
                            line_idx++;
                        }
                    }
                }
            }

            bool in_fence = false;
            string fence_marker = "";
            for (int i = line_idx; i < lines.length && i < cursor_line; i++) {
                string trimmed = lines[i].strip ();
                if (!in_fence) {
                    if (trimmed.has_prefix ("```") || trimmed.has_prefix ("~~~")) {
                        in_fence = true;
                        fence_marker = trimmed.substring (0, 3);
                        continue;
                    }
                    if (trimmed == "---") {
                        slide_idx++;
                    }
                } else {
                    if (trimmed.has_prefix (fence_marker)) {
                        in_fence = false;
                        fence_marker = "";
                    }
                }
            }

            slide_idx = slide_idx.clamp (0, total - 1);
            slide_indicator_label.label = "Slide %d / %d".printf (slide_idx + 1, total);

            if (!loading_buffers) {
                current_slide_idx = slide_idx;
                if (presentation != null) {
                    presentation.current_slide_index = slide_idx;
                }
            }
        }

        public void set_presentation (Presentation? pres) {
            this.presentation = pres;
            if (refresh_timeout_id != 0) {
                GLib.Source.remove (refresh_timeout_id);
                refresh_timeout_id = 0;
            }
            loading_buffers = true;
            if (pres != null) {
                if (pres.web_deck == null) {
                    pres.web_deck = new WebDeckModel ();
                }
                md_buffer.begin_irreversible_action ();
                md_buffer.text = pres.web_deck.markdown_source;
                md_buffer.end_irreversible_action ();

                css_buffer.begin_irreversible_action ();
                css_buffer.text = pres.web_deck.css_stylesheet;
                css_buffer.end_irreversible_action ();

                current_slide_idx = pres.current_slide_index;
                preview_view.load_presentation (pres, current_slide_idx);
            } else {
                md_buffer.text = "";
                css_buffer.text = "";
            }
            loading_buffers = false;
            update_slide_indicator ();
        }

        public IUndoContext get_undo_context () {
            return undo_context;
        }

        public void show_slide (int idx, int build_step = int.MAX) {
            current_slide_idx = idx;
            preview_view.show_slide (idx, build_step);
        }

        public void update_theme_live (ThemePreset theme, Gee.HashMap<string, string>? overrides = null) {
            preview_view.update_theme_live (theme, overrides);
        }

        private bool is_css_active () {
            return css_tab_btn != null && css_tab_btn.active;
        }

        public void insert_text_at_cursor (string text) {
            var buf = is_css_active () ? css_buffer : md_buffer;
            buf.begin_user_action ();
            buf.insert_at_cursor (text, -1);
            buf.end_user_action ();
        }

        public int find_text (string query, bool forward = true) {
            md_search_settings.search_text = (query != "") ? query : null;
            if (query == "") return 0;
            bool use_css = is_css_active ();
            var buf = use_css ? css_buffer : md_buffer;
            var view = use_css ? css_view : md_view;
            var ctx = use_css ? css_search_ctx : md_search_ctx;

            Gtk.TextIter start, end, cursor, mstart, mend;
            bool wrapped;
            buf.get_iter_at_mark (out cursor, buf.get_insert ());
            if (!forward) {
                if (buf.get_selection_bounds (out start, out end)) cursor = start;
                if (ctx.backward (cursor, out mstart, out mend, out wrapped)) {
                    buf.select_range (mstart, mend);
                    view.scroll_to_iter (mstart, 0.2, false, 0.0, 0.5);
                }
            } else {
                if (buf.get_selection_bounds (out start, out end)) cursor = end;
                if (ctx.forward (cursor, out mstart, out mend, out wrapped)) {
                    buf.select_range (mstart, mend);
                    view.scroll_to_iter (mstart, 0.2, false, 0.0, 0.5);
                }
            }
            return ctx.get_occurrences_count ();
        }

        public bool replace_current (string query, string replacement) {
            md_search_settings.search_text = (query != "") ? query : null;
            if (query == "") return false;
            bool use_css = is_css_active ();
            var buf = use_css ? css_buffer : md_buffer;
            var ctx = use_css ? css_search_ctx : md_search_ctx;
            Gtk.TextIter start, end;
            if (!buf.get_selection_bounds (out start, out end)) {
                find_text (query, true);
                if (!buf.get_selection_bounds (out start, out end)) return false;
            }
            try {
                bool replaced = ctx.replace (start, end, replacement, -1);
                if (replaced) find_text (query, true);
                return replaced;
            } catch (GLib.Error e) {
                return false;
            }
        }

        public int replace_all (string query, string replacement) {
            md_search_settings.search_text = (query != "") ? query : null;
            if (query == "") return 0;
            var ctx = is_css_active () ? css_search_ctx : md_search_ctx;
            try {
                return (int) ctx.replace_all (replacement, -1);
            } catch (GLib.Error e) {
                return 0;
            }
        }

        public void clear_search () {
            if (md_search_settings != null) md_search_settings.search_text = null;
        }

        private void on_buffer_changed () {
            if (loading_buffers || presentation == null || presentation.web_deck == null) return;

            presentation.web_deck.markdown_source = md_buffer.text;
            presentation.web_deck.css_stylesheet = css_buffer.text;
            deck_modified ();

            if (refresh_timeout_id != 0) {
                GLib.Source.remove (refresh_timeout_id);
            }
            refresh_timeout_id = GLib.Timeout.add (250, () => {
                refresh_timeout_id = 0;
                if (presentation != null) {
                    preview_view.load_presentation (presentation, current_slide_idx);
                }
                return GLib.Source.REMOVE;
            });
        }

        public override void dispose () {
            if (refresh_timeout_id != 0) {
                GLib.Source.remove (refresh_timeout_id);
                refresh_timeout_id = 0;
            }
            if (dark_notify_id != 0) {
                Adw.StyleManager.get_default ().disconnect (dark_notify_id);
                dark_notify_id = 0;
            }
            if (elrond_updated_id != 0) {
                ElrondAiService.get_default ().disconnect (elrond_updated_id);
                elrond_updated_id = 0;
            }
            if (cursor_notify_id != 0 && md_buffer != null) {
                md_buffer.disconnect (cursor_notify_id);
                cursor_notify_id = 0;
            }
            if (md_changed_id != 0 && md_buffer != null) {
                md_buffer.disconnect (md_changed_id);
                md_changed_id = 0;
            }
            if (css_changed_id != 0 && css_buffer != null) {
                css_buffer.disconnect (css_changed_id);
                css_changed_id = 0;
            }
            base.dispose ();
        }
    }
}
