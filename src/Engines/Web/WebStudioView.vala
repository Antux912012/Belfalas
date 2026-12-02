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
        private Gtk.ToggleButton html_tab_btn;
        private Gtk.ToggleButton show_template_btn;

        private GtkSource.Buffer md_buffer;
        private GtkSource.Buffer css_buffer;
        private GtkSource.Buffer html_buffer;
        private GtkSource.View md_view;
        private GtkSource.View css_view;
        private GtkSource.View html_view;

        private WebPreviewView preview_view;
        private SourceBufferUndoContext undo_context;
        private Presentation? presentation = null;
        private bool loading_buffers = false;
        private uint refresh_timeout_id = 0;
        private int current_slide_idx = 0;
        private ulong dark_notify_id = 0;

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

            html_tab_btn = new Gtk.ToggleButton.with_label ("Template.html");
            html_tab_btn.group = md_tab_btn;
            html_tab_btn.add_css_class ("flat");
            html_tab_btn.visible = false;

            show_template_btn = new Gtk.ToggleButton.with_label ("Template");
            show_template_btn.tooltip_text = "Show/hide Template.html tab";
            show_template_btn.add_css_class ("flat");
            show_template_btn.hexpand = true;
            show_template_btn.halign = Gtk.Align.END;

            tab_bar.append (md_tab_btn);
            tab_bar.append (css_tab_btn);
            tab_bar.append (html_tab_btn);
            tab_bar.append (show_template_btn);
            left_box.append (tab_bar);
            left_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            editor_stack = new Gtk.Stack ();
            editor_stack.hexpand = true;
            editor_stack.vexpand = true;

            var lang_mgr = GtkSource.LanguageManager.get_default ();
            md_buffer = create_source_buffer (lang_mgr, "markdown");
            css_buffer = create_source_buffer (lang_mgr, "css");
            html_buffer = create_source_buffer (lang_mgr, "html");

            md_view = create_source_view (md_buffer);
            css_view = create_source_view (css_buffer);
            html_view = create_source_view (html_buffer);

            editor_stack.add_named (wrap_scroller (md_view), "md");
            editor_stack.add_named (wrap_scroller (css_view), "css");
            editor_stack.add_named (wrap_scroller (html_view), "html");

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
            html_tab_btn.toggled.connect (() => {
                if (html_tab_btn.active) {
                    editor_stack.visible_child_name = "html";
                    undo_context.buffer = html_buffer;
                }
            });
            show_template_btn.toggled.connect (() => {
                html_tab_btn.visible = show_template_btn.active;
                if (!show_template_btn.active && html_tab_btn.active) {
                    md_tab_btn.active = true;
                }
            });

            undo_context.buffer = md_buffer;

            // Sync scheme with Adw.StyleManager.dark
            var style_mgr = Adw.StyleManager.get_default ();
            apply_color_scheme (style_mgr.dark);
            dark_notify_id = style_mgr.notify["dark"].connect (() => {
                apply_color_scheme (style_mgr.dark);
            });

            // Buffer change handlers
            md_buffer.changed.connect (() => on_buffer_changed ());
            css_buffer.changed.connect (() => on_buffer_changed ());
            html_buffer.changed.connect (() => on_buffer_changed ());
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
                html_buffer.style_scheme = scheme;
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

                html_buffer.begin_irreversible_action ();
                html_buffer.text = pres.web_deck.html_template;
                html_buffer.end_irreversible_action ();

                current_slide_idx = pres.current_slide_index;
                preview_view.load_presentation (pres, current_slide_idx);
            } else {
                md_buffer.text = "";
                css_buffer.text = "";
                html_buffer.text = "";
            }
            loading_buffers = false;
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

        private void on_buffer_changed () {
            if (loading_buffers || presentation == null || presentation.web_deck == null) return;

            presentation.web_deck.markdown_source = md_buffer.text;
            presentation.web_deck.css_stylesheet = css_buffer.text;
            presentation.web_deck.html_template = html_buffer.text;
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
            base.dispose ();
        }
    }
}
