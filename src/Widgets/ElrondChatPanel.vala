/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Widgets {

    internal class ElrondChatSession : GLib.Object {
        public string title { owned get; set; default = "New Chat"; }
        public Gee.ArrayList<ElrondChatTurn> turns { get; private set; }

        public ElrondChatSession (string title = "New Chat") {
            this.title = title;
            this.turns = new Gee.ArrayList<ElrondChatTurn> ();
        }
    }

    internal class ElrondPanelCodeBlock : Gtk.Box {
        private string code_text;
        private Gtk.ScrolledWindow scroller;
        private Gtk.Button? expand_btn = null;
        private bool expanded = false;

        public signal void insert_requested (string code);
        public signal void copy_requested (string code);

        public ElrondPanelCodeBlock (string code, string lang) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.code_text = code;
            add_css_class ("elrond-code-block");
            margin_top = 4;
            margin_bottom = 4;

            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            header.add_css_class ("elrond-code-header");

            var lang_lbl = new Gtk.Label (lang.length > 0 ? lang.up () : "TEXT") {
                css_classes = { "dim-label", "caption", "monospace" },
                xalign = 0
            };
            header.append (lang_lbl);
            header.append (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { hexpand = true });

            var btn_copy = new Gtk.Button.from_icon_name ("edit-copy-symbolic") {
                tooltip_text = "Copy code",
                css_classes = { "flat" }
            };
            btn_copy.clicked.connect (() => copy_requested (this.code_text));
            header.append (btn_copy);

            var btn_insert = new Gtk.Button.from_icon_name ("insert-text-symbolic") {
                tooltip_text = "Insert on Slide",
                css_classes = { "flat" }
            };
            btn_insert.clicked.connect (() => insert_requested (this.code_text));
            header.append (btn_insert);

            append (header);

            var buf = new GtkSource.Buffer (null);
            buf.text = code;
            buf.highlight_syntax = true;

            var lm = GtkSource.LanguageManager.get_default ();
            var src_lang = lm.get_language (map_language_id (lang));
            if (src_lang != null) {
                buf.language = src_lang;
            }
            apply_active_scheme (buf);

            var view = new GtkSource.View.with_buffer (buf) {
                editable = false,
                cursor_visible = false,
                wrap_mode = Gtk.WrapMode.WORD_CHAR,
                monospace = true,
                show_line_numbers = false,
                highlight_current_line = false,
                top_margin = 6,
                bottom_margin = 6,
                left_margin = 8,
                right_margin = 8
            };
            view.add_css_class ("elrond-code-view");

            int line_count = code.split ("\n").length;
            bool is_long = line_count > 12;

            scroller = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                vscrollbar_policy = is_long ? Gtk.PolicyType.AUTOMATIC : Gtk.PolicyType.NEVER,
                propagate_natural_height = true,
                max_content_height = 280
            };
            scroller.set_child (view);
            append (scroller);

            if (is_long) {
                expand_btn = new Gtk.Button.with_label ("Expand (%d lines)".printf (line_count)) {
                    css_classes = { "flat", "caption" },
                    halign = Gtk.Align.CENTER
                };
                expand_btn.clicked.connect (() => {
                    expanded = !expanded;
                    if (expanded) {
                        scroller.max_content_height = 1800;
                        scroller.vscrollbar_policy = Gtk.PolicyType.NEVER;
                        expand_btn.label = "Collapse";
                    } else {
                        scroller.max_content_height = 280;
                        scroller.vscrollbar_policy = Gtk.PolicyType.AUTOMATIC;
                        expand_btn.label = "Expand (%d lines)".printf (line_count);
                    }
                });
                append (expand_btn);
            }
        }

        private static string map_language_id (string lang) {
            string l = lang.down ().strip ();
            if (l == "tex" || l == "latex") return "latex";
            if (l == "md" || l == "qmd" || l == "markdown") return "markdown";
            if (l == "py" || l == "python") return "python3";
            if (l == "sh" || l == "bash") return "sh";
            if (l == "css") return "css";
            if (l == "html") return "html";
            if (l == "json") return "json";
            return l;
        }

        private static void apply_active_scheme (GtkSource.Buffer buf) {
            var sm = GtkSource.StyleSchemeManager.get_default ();
            var settings = Belfalas.Services.Settings.get_default ();
            bool is_dark = Adw.StyleManager.get_default ().dark;
            GtkSource.StyleScheme? scheme = null;

            if (settings.app_theme == "dark" || (settings.app_theme == "system" && is_dark)) {
                scheme = sm.get_scheme ("Adwaita-dark") ?? sm.get_scheme ("classic-dark");
            } else if (settings.app_theme == "sepia") {
                scheme = sm.get_scheme ("solarized-light") ?? sm.get_scheme ("Adwaita");
            } else {
                scheme = sm.get_scheme ("Adwaita") ?? sm.get_scheme ("classic");
            }

            if (scheme != null) {
                buf.style_scheme = scheme;
            }
        }
    }

    internal class ElrondPanelUserMessage : Gtk.Box {
        public string message_text { get; private set; }

        public signal void copy_requested (string text);
        public signal void edit_requested (string text);

        public ElrondPanelUserMessage (string text) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 4);
            this.message_text = text;
            this.halign = Gtk.Align.END;
            this.margin_start = 36;
            add_css_class ("elrond-message-row");

            var bubble = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            bubble.add_css_class ("elrond-user-bubble");

            var lbl = new Gtk.Label (text) {
                xalign = 0,
                wrap = true,
                wrap_mode = Pango.WrapMode.WORD_CHAR,
                selectable = true
            };
            bubble.append (lbl);
            append (bubble);

            var actions = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 2) {
                halign = Gtk.Align.END
            };
            actions.add_css_class ("elrond-hover-actions");

            var btn_copy = new Gtk.Button.from_icon_name ("edit-copy-symbolic") {
                tooltip_text = "Copy prompt",
                css_classes = { "flat", "caption" }
            };
            btn_copy.clicked.connect (() => copy_requested (this.message_text));
            actions.append (btn_copy);

            var btn_edit = new Gtk.Button.from_icon_name ("document-edit-symbolic") {
                tooltip_text = "Edit & resend",
                css_classes = { "flat", "caption" }
            };
            btn_edit.clicked.connect (() => edit_requested (this.message_text));
            actions.append (btn_edit);

            append (actions);
        }
    }

    internal class ElrondPanelAssistantCard : Gtk.Box {
        private Gtk.Expander thinking_expander;
        private Gtk.Spinner thinking_spinner;
        private Gtk.Image thinking_done_icon;
        private Gtk.Label thinking_label;
        private Gtk.Label thinking_detail_label;

        private Gtk.Box body_box;
        private Gtk.Label? stream_label = null;
        private Gtk.Box footer_box;

        private string raw_markdown = "";
        private int64 start_time_us = 0;

        public signal void insert_slide_requested (string text);
        public signal void apply_notes_requested (string notes);
        public signal void copy_requested (string text);
        public signal void regenerate_requested ();
        public signal void delete_requested (ElrondPanelAssistantCard self_card);

        public ElrondPanelAssistantCard (string thinking_status = "Thinking…", string context_summary = "") {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 8);
            this.hexpand = true;
            this.start_time_us = GLib.get_monotonic_time ();
            add_css_class ("elrond-assistant-message");
            add_css_class ("elrond-message-row");

            var header_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            thinking_spinner = new Gtk.Spinner () {
                spinning = true,
                visible = true
            };
            thinking_done_icon = new Gtk.Image.from_icon_name ("emblem-ok-symbolic") {
                visible = false
            };
            thinking_done_icon.add_css_class ("dim-label");
            thinking_label = new Gtk.Label (thinking_status) {
                css_classes = { "caption", "dim-label" },
                xalign = 0
            };
            header_box.append (thinking_spinner);
            header_box.append (thinking_done_icon);
            header_box.append (thinking_label);

            thinking_detail_label = new Gtk.Label (
                context_summary.length > 0 ? context_summary : "Active presentation context"
            ) {
                xalign = 0,
                wrap = true,
                wrap_mode = Pango.WrapMode.WORD_CHAR,
                css_classes = { "caption", "dim-label" },
                margin_top = 4,
                margin_start = 4,
                margin_end = 4,
                margin_bottom = 2
            };

            thinking_expander = new Gtk.Expander (null) {
                label_widget = header_box,
                expanded = false,
                child = thinking_detail_label
            };
            thinking_expander.add_css_class ("elrond-thinking-expander");
            append (thinking_expander);

            body_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                hexpand = true
            };
            append (body_box);

            stream_label = new Gtk.Label ("") {
                xalign = 0,
                wrap = true,
                wrap_mode = Pango.WrapMode.WORD_CHAR,
                selectable = true,
                visible = false
            };
            body_box.append (stream_label);

            // Response card action row
            footer_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
                halign = Gtk.Align.START,
                visible = false
            };
            footer_box.add_css_class ("elrond-hover-actions");

            var btn_insert_slide = new Gtk.Button.with_label ("Insert on Slide") {
                tooltip_text = "Insert response content onto the active slide",
                css_classes = { "flat", "caption", "suggested-action" }
            };
            btn_insert_slide.clicked.connect (() => insert_slide_requested (this.raw_markdown));
            footer_box.append (btn_insert_slide);

            var btn_apply_notes = new Gtk.Button.with_label ("Apply Notes") {
                tooltip_text = "Apply response as speaker notes for the active slide",
                css_classes = { "flat", "caption" }
            };
            btn_apply_notes.clicked.connect (() => apply_notes_requested (this.raw_markdown));
            footer_box.append (btn_apply_notes);

            var btn_copy = new Gtk.Button.from_icon_name ("edit-copy-symbolic") {
                tooltip_text = "Copy",
                css_classes = { "flat", "caption" }
            };
            btn_copy.clicked.connect (() => copy_requested (this.raw_markdown));
            footer_box.append (btn_copy);

            var btn_regen = new Gtk.Button.from_icon_name ("view-refresh-symbolic") {
                tooltip_text = "Regenerate",
                css_classes = { "flat", "caption" }
            };
            btn_regen.clicked.connect (() => regenerate_requested ());
            footer_box.append (btn_regen);

            var btn_del = new Gtk.Button.from_icon_name ("user-trash-symbolic") {
                tooltip_text = "Delete message",
                css_classes = { "flat", "caption" }
            };
            btn_del.clicked.connect (() => delete_requested (this));
            footer_box.append (btn_del);

            append (footer_box);
        }

        public void finish_response (string full_markdown, GLib.Regex? code_rx, GLib.Regex? bold_rx) {
            this.raw_markdown = full_markdown;
            double elapsed_s = (GLib.get_monotonic_time () - start_time_us) / 1000000.0;
            thinking_spinner.spinning = false;
            thinking_spinner.visible = false;
            thinking_done_icon.visible = true;
            thinking_label.label = "Completed in %.1fs".printf (double.max (0.1, elapsed_s));
            thinking_expander.expanded = false;

            if (stream_label != null) {
                body_box.remove (stream_label);
                stream_label = null;
            }

            render_markdown_into_body (full_markdown, code_rx, bold_rx);
            footer_box.visible = true;
        }

        private void render_markdown_into_body (string raw, GLib.Regex? code_rx, GLib.Regex? bold_rx) {
            string[] lines = raw.split ("\n");
            var text_buf = new GLib.StringBuilder ();
            var code_buf = new GLib.StringBuilder ();
            bool in_code = false;
            string code_lang = "";

            for (int i = 0; i < lines.length; i++) {
                string line = lines[i];
                if (line.has_prefix ("```")) {
                    if (!in_code) {
                        if (text_buf.len > 0) {
                            append_text_segment (text_buf.str.strip (), code_rx, bold_rx);
                            text_buf.truncate (0);
                        }
                        in_code = true;
                        code_lang = line.substring (3).strip ();
                    } else {
                        in_code = false;
                        append_code_segment (code_buf.str.strip (), code_lang);
                        code_buf.truncate (0);
                    }
                } else if (in_code) {
                    code_buf.append (line + "\n");
                } else {
                    text_buf.append (line + "\n");
                }
            }

            if (in_code && code_buf.len > 0) {
                append_code_segment (code_buf.str.strip (), code_lang);
            } else if (text_buf.len > 0) {
                append_text_segment (text_buf.str.strip (), code_rx, bold_rx);
            }
        }

        private void append_text_segment (string text, GLib.Regex? code_rx, GLib.Regex? bold_rx) {
            if (text.length == 0) return;
            var lbl = new Gtk.Label (null) {
                xalign = 0,
                wrap = true,
                wrap_mode = Pango.WrapMode.WORD_CHAR,
                selectable = true,
                use_markup = true
            };
            lbl.set_markup (format_inline_pango (text, code_rx, bold_rx));
            body_box.append (lbl);
        }

        private void append_code_segment (string code, string lang) {
            if (code.length == 0) return;
            var block = new ElrondPanelCodeBlock (code, lang);
            block.insert_requested.connect ((c) => insert_slide_requested (c));
            block.copy_requested.connect ((c) => copy_requested (c));
            body_box.append (block);
        }

        private static string format_inline_pango (string raw, GLib.Regex? code_rx, GLib.Regex? bold_rx) {
            string escaped = GLib.Markup.escape_text (raw);
            try {
                if (code_rx == null || bold_rx == null) {
                    return escaped;
                }
                var code_spans = new Gee.ArrayList<string> ();
                string protected_str = code_rx.replace_eval (escaped, -1, 0, 0, (mi, res) => {
                    string placeholder = "\x01CODE%d\x02".printf (code_spans.size);
                    code_spans.add ("<tt>" + mi.fetch (1) + "</tt>");
                    res.append (placeholder);
                    return false;
                });
                protected_str = bold_rx.replace (protected_str, -1, 0, "<b>\\1</b>");
                for (int i = 0; i < code_spans.size; i++) {
                    protected_str = protected_str.replace ("\x01CODE%d\x02".printf (i), code_spans.get (i));
                }
                if (Pango.parse_markup (protected_str, -1, 0, null, null, null)) {
                    return protected_str;
                }
            } catch (GLib.Error e) {
                return escaped;
            }
            return escaped;
        }
    }

    /**
     * Dockable Elrond AI side panel for Belfalas's right split view.
     * Integrates directly with ElrondAiService, ElrondEngineController, and active Presentation/Slide context.
     */
    public class ElrondChatPanel : Gtk.Box {

        public signal void insert_text_requested (string text);
        public signal void apply_notes_requested (string notes);
        public signal void close_requested ();
        public signal void open_settings_requested ();

        private static GLib.Regex? cached_bold_rx = null;
        private static GLib.Regex? cached_code_rx = null;

        private ElrondAiService ai;
        private ElrondEngineController engine_ctrl;
        private ulong ai_config_hid = 0;
        private ulong engine_status_hid = 0;

        private Presentation? presentation = null;
        private SlideModel? current_slide = null;
        private HistoryManager? history = null;

        private Gtk.MenuButton session_btn;
        private Gtk.SearchEntry session_search;
        private Gtk.ListBox session_list;
        private Gtk.Popover session_popover;

        private Gtk.Stack content_stack;
        private Gtk.ScrolledWindow scroller;
        private Gtk.Box message_list;
        private Gtk.Button scroll_bottom_btn;

        // Composer widgets
        private Gtk.CheckButton chip_slide;
        private Gtk.CheckButton chip_notes;
        private Gtk.TextView input_view;
        private Gtk.MenuButton model_pill;
        private Gtk.Label ctx_meter_lbl;
        private Gtk.Button primary_btn;

        private GLib.Cancellable? cancellable = null;
        private Gee.ArrayList<ElrondChatSession> sessions = new Gee.ArrayList<ElrondChatSession> ();
        private ElrondChatSession active_session;
        private bool is_busy = false;
        private uint64 active_request_id = 0;
        private bool auto_scroll_paused = false;
        private uint scroll_idle_id = 0;

        public ElrondChatPanel () {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
        }

        construct {
            hexpand = true;
            vexpand = true;
            add_css_class ("elrond-chat-panel");

            ai = ElrondAiService.get_default ();
            engine_ctrl = ElrondEngineController.get_default ();

            active_session = new ElrondChatSession ("Current Deck");
            sessions.add (active_session);

            var toolbar_view = new Adw.ToolbarView ();
            toolbar_view.vexpand = true;
            toolbar_view.hexpand = true;
            toolbar_view.add_top_bar (build_top_bar ());
            toolbar_view.set_content (build_center_stack ());
            toolbar_view.add_bottom_bar (build_composer ());
            append (toolbar_view);

            ai_config_hid = ai.config_changed.connect (() => refresh_model_pill ());
            engine_status_hid = engine_ctrl.status_updated.connect ((msg, busy, frac) => refresh_model_pill ());

            refresh_model_pill ();
            refresh_context_meter ();
        }

        public override void dispose () {
            if (scroll_idle_id != 0) {
                GLib.Source.remove (scroll_idle_id);
                scroll_idle_id = 0;
            }
            if (cancellable != null) {
                cancellable.cancel ();
                cancellable = null;
            }
            if (ai_config_hid != 0 && ai != null) {
                ai.disconnect (ai_config_hid);
                ai_config_hid = 0;
            }
            if (engine_status_hid != 0 && engine_ctrl != null) {
                engine_ctrl.disconnect (engine_status_hid);
                engine_status_hid = 0;
            }
            base.dispose ();
        }

        public void set_context (Presentation? pres, SlideModel? slide, HistoryManager? history = null) {
            this.presentation = pres;
            this.current_slide = slide;
            this.history = history;
            refresh_context_meter ();
        }

        public void focus_input () {
            if (input_view != null) {
                input_view.grab_focus ();
            }
        }

        public void clear_chat_history () {
            start_new_chat ();
        }

        public void submit_external_prompt (string prompt) {
            if (is_busy || prompt.strip ().length == 0) return;
            submit_prompt_async.begin (prompt.strip (), null);
        }

        private static string utf8_truncate (string s, int max_chars) {
            if (max_chars <= 0) return "";
            if (s.char_count () <= max_chars) return s;
            int byte_end = s.index_of_nth_char (max_chars);
            if (byte_end < 0) return s;
            return s.substring (0, byte_end) + "…";
        }

        public void refresh_model_pill () {
            if (model_pill == null) return;
            if (engine_ctrl.is_ready && engine_ctrl.active_model_name.length > 0) {
                string model = utf8_truncate (engine_ctrl.active_model_name, 18);
                string backend = "CPU";
                if (engine_ctrl.hardware_probe_result != null &&
                    engine_ctrl.hardware_probe_result.selected_device != null &&
                    engine_ctrl.hardware_probe_result.effective_tier != ElrondHardwareTier.TIER_5_LEGACY_OR_CPU) {
                    backend = "Vulkan";
                }
                model_pill.label = "%s · %s".printf (model, backend);
            } else {
                var prov = ai.active_provider;
                string model = utf8_truncate (ai.get_model_for (prov), 16);
                model_pill.label = "%s · %s".printf (prov.get_display_name (), model);
            }
        }

        private Adw.HeaderBar build_top_bar () {
            var header = new Adw.HeaderBar () {
                show_start_title_buttons = false,
                show_end_title_buttons = false
            };
            header.add_css_class ("flat");

            session_popover = new Gtk.Popover ();
            var pop_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                margin_top = 8,
                margin_bottom = 8,
                margin_start = 8,
                margin_end = 8,
                width_request = 230
            };
            session_search = new Gtk.SearchEntry () {
                placeholder_text = "Search sessions…"
            };
            session_search.search_changed.connect (rebuild_session_list);
            pop_box.append (session_search);

            session_list = new Gtk.ListBox () {
                selection_mode = Gtk.SelectionMode.NONE,
                css_classes = { "boxed-list" }
            };
            var pop_scroll = new Gtk.ScrolledWindow () {
                child = session_list,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                max_content_height = 200,
                propagate_natural_height = true
            };
            pop_box.append (pop_scroll);
            session_popover.set_child (pop_box);

            session_btn = new Gtk.MenuButton () {
                label = active_session.title,
                popover = session_popover,
                css_classes = { "flat" },
                tooltip_text = "Switch chat session"
            };
            header.pack_start (session_btn);

            var btn_new = new Gtk.Button.from_icon_name ("list-add-symbolic") {
                tooltip_text = "New Chat",
                css_classes = { "flat" }
            };
            btn_new.clicked.connect (start_new_chat);
            header.pack_end (btn_new);

            var btn_settings = new Gtk.Button.from_icon_name ("emblem-system-symbolic") {
                tooltip_text = "Elrond AI Settings",
                css_classes = { "flat" }
            };
            btn_settings.clicked.connect (() => open_settings_requested ());
            header.pack_end (btn_settings);

            var btn_close = new Gtk.Button.from_icon_name ("window-close-symbolic") {
                tooltip_text = "Close Elrond Panel",
                css_classes = { "flat" }
            };
            btn_close.clicked.connect (() => close_requested ());
            header.pack_end (btn_close);

            rebuild_session_list ();
            return header;
        }

        private Gtk.Widget build_center_stack () {
            content_stack = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.CROSSFADE,
                transition_duration = 150,
                hexpand = true,
                vexpand = true
            };

            // Empty State
            var status_page = new Adw.StatusPage () {
                title = "Elrond AI",
                description = "Slide copilot for drafting, speaker notes, layouts, and hardware optimization"
            };
            status_page.add_css_class ("compact");
            try {
                GLib.resources_get_info ("/io/github/Antux912012/Belfalas/icons/ai-elrond.png", GLib.ResourceLookupFlags.NONE, null, null);
                status_page.paintable = Gdk.Texture.from_resource ("/io/github/Antux912012/Belfalas/icons/ai-elrond.png");
            } catch (GLib.Error e) {
                status_page.icon_name = "applications-science-symbolic";
            }

            var quick_flow = new Gtk.FlowBox () {
                selection_mode = Gtk.SelectionMode.NONE,
                row_spacing = 8,
                column_spacing = 8,
                halign = Gtk.Align.CENTER,
                max_children_per_line = 2
            };

            string[] quick_actions = {
                "Rewrite for Clarity",
                "Expand Speaker Notes",
                "Suggest Layout",
                "Generate Summary Slide",
                "Hardware Optimize"
            };
            foreach (string action_label in quick_actions) {
                string act = action_label;
                var pill = new Gtk.Button.with_label (act) {
                    css_classes = { "pill" }
                };
                pill.clicked.connect (() => trigger_quick_action (act));
                quick_flow.append (pill);
            }
            status_page.set_child (quick_flow);
            content_stack.add_named (status_page, "empty");

            // Chat Stream + Smart Auto-Scroll Overlay
            var overlay = new Gtk.Overlay ();

            message_list = new Gtk.Box (Gtk.Orientation.VERTICAL, 16) {
                margin_top = 14,
                margin_bottom = 14,
                margin_start = 14,
                margin_end = 14,
                hexpand = true
            };

            scroller = new Gtk.ScrolledWindow () {
                child = message_list,
                hexpand = true,
                vexpand = true,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vscrollbar_policy = Gtk.PolicyType.AUTOMATIC
            };
            var vadj = scroller.get_vadjustment ();
            if (vadj != null) {
                vadj.value_changed.connect (() => {
                    double dist = vadj.get_upper () - (vadj.get_value () + vadj.get_page_size ());
                    if (dist > 40.0) {
                        auto_scroll_paused = true;
                        scroll_bottom_btn.visible = true;
                    } else {
                        auto_scroll_paused = false;
                        scroll_bottom_btn.visible = false;
                    }
                });
            }
            overlay.set_child (scroller);

            scroll_bottom_btn = new Gtk.Button.from_icon_name ("go-down-symbolic") {
                tooltip_text = "Scroll to bottom",
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.END,
                margin_bottom = 10,
                visible = false,
                css_classes = { "pill", "elrond-scroll-pill" }
            };
            scroll_bottom_btn.clicked.connect (() => {
                auto_scroll_paused = false;
                scroll_bottom_btn.visible = false;
                scroll_to_bottom (true);
            });
            overlay.add_overlay (scroll_bottom_btn);

            content_stack.add_named (overlay, "chat");
            content_stack.set_visible_child_name ("empty");
            return content_stack;
        }

        private Gtk.Widget build_composer () {
            var outer = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                margin_start = 10,
                margin_end = 10,
                margin_bottom = 10,
                margin_top = 4
            };

            // Compact quick-actions bar always accessible
            var qa_scroll = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                vscrollbar_policy = Gtk.PolicyType.NEVER
            };
            var qa_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            string[] actions = {
                "Rewrite for Clarity",
                "Expand Speaker Notes",
                "Suggest Layout",
                "Generate Summary Slide",
                "Hardware Optimize"
            };
            foreach (string action_name in actions) {
                string act = action_name;
                var btn = new Gtk.Button.with_label (act) {
                    css_classes = { "flat", "caption", "pill" }
                };
                btn.clicked.connect (() => trigger_quick_action (act));
                qa_box.append (btn);
            }
            qa_scroll.set_child (qa_box);
            outer.append (qa_scroll);

            var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            card.add_css_class ("elrond-composer");

            // Context toggles strip
            var ctx_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            chip_slide = new Gtk.CheckButton.with_label ("Current Slide") {
                active = true,
                css_classes = { "caption" }
            };
            chip_slide.toggled.connect (refresh_context_meter);
            ctx_row.append (chip_slide);

            chip_notes = new Gtk.CheckButton.with_label ("Speaker Notes") {
                active = true,
                css_classes = { "caption" }
            };
            chip_notes.toggled.connect (refresh_context_meter);
            ctx_row.append (chip_notes);
            card.append (ctx_row);

            // Auto-growing input
            var input_scroll = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                propagate_natural_height = true,
                min_content_height = 36,
                max_content_height = 120
            };
            input_view = new Gtk.TextView () {
                wrap_mode = Gtk.WrapMode.WORD_CHAR,
                accepts_tab = false
            };
            input_view.add_css_class ("inline");
            input_view.buffer.changed.connect (refresh_context_meter);

            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
                if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter) {
                    if ((state & Gdk.ModifierType.SHIFT_MASK) == 0) {
                        if (!is_busy) {
                            string t = input_view.buffer.text.strip ();
                            if (t.length > 0) {
                                submit_prompt_async.begin (t, null);
                            }
                        }
                        return true;
                    }
                }
                return false;
            });
            input_view.add_controller (key_ctrl);

            input_scroll.set_child (input_view);
            card.append (input_scroll);

            // Footer
            var footer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);

            var pop = new Gtk.Popover ();
            var pop_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                margin_top = 6,
                margin_bottom = 6,
                margin_start = 6,
                margin_end = 6
            };
            var btn_detect = new Gtk.Button.with_label ("Auto-Detect Local AI Servers") {
                css_classes = { "flat" }
            };
            btn_detect.clicked.connect (() => {
                pop.popdown ();
                engine_ctrl.probe_servers_async.begin ((obj, res) => {
                    engine_ctrl.probe_servers_async.end (res);
                    refresh_model_pill ();
                });
            });
            pop_box.append (btn_detect);

            var btn_hw = new Gtk.Button.with_label ("Optimize Local Hardware Tier") {
                css_classes = { "flat" }
            };
            btn_hw.clicked.connect (() => {
                pop.popdown ();
                run_hardware_optimize_async.begin ();
            });
            pop_box.append (btn_hw);

            var btn_ai_prefs = new Gtk.Button.with_label ("Elrond AI Settings…") {
                css_classes = { "flat" }
            };
            btn_ai_prefs.clicked.connect (() => {
                pop.popdown ();
                open_settings_requested ();
            });
            pop_box.append (btn_ai_prefs);
            pop.set_child (pop_box);

            model_pill = new Gtk.MenuButton () {
                css_classes = { "flat", "pill", "caption" },
                tooltip_text = "Active AI provider, model, and compute backend",
                popover = pop
            };
            footer.append (model_pill);

            footer.append (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { hexpand = true });

            ctx_meter_lbl = new Gtk.Label ("0% ctx") {
                css_classes = { "caption", "dim-label" },
                valign = Gtk.Align.CENTER
            };
            footer.append (ctx_meter_lbl);

            primary_btn = new Gtk.Button.from_icon_name ("go-up-symbolic") {
                width_request = 32,
                height_request = 32,
                tooltip_text = "Send (Enter)",
                css_classes = { "circular", "suggested-action" }
            };
            primary_btn.clicked.connect (() => {
                if (is_busy) {
                    if (cancellable != null && !cancellable.is_cancelled ()) {
                        cancellable.cancel ();
                    }
                } else {
                    string t = input_view.buffer.text.strip ();
                    if (t.length > 0) {
                        submit_prompt_async.begin (t, null);
                    }
                }
            });
            footer.append (primary_btn);

            card.append (footer);
            outer.append (card);
            return outer;
        }

        private void trigger_quick_action (string action_label) {
            if (is_busy) return;

            if (action_label == "Hardware Optimize") {
                run_hardware_optimize_async.begin ();
                return;
            }

            string prompt_text = action_label;
            string custom_built = "";
            if (presentation != null) {
                switch (action_label) {
                    case "Rewrite for Clarity":
                        custom_built = ElrondAiService.build_refine_prompt (
                            presentation, current_slide,
                            "Rewrite the active slide text for crisp clarity, active voice, and strong visual scannability."
                        );
                        break;
                    case "Expand Speaker Notes":
                        custom_built = ElrondAiService.build_speaker_notes_prompt (
                            presentation, current_slide,
                            "Expand into rich, natural presenter talking points with smooth transitions and key takeaways."
                        );
                        break;
                    case "Suggest Layout":
                        custom_built = ElrondAiService.build_slide_draft_prompt (
                            presentation, current_slide,
                            "Suggest the ideal slide layout (Title Cover, Title + Bullets, Two Columns, Quote, or Image + Caption) and restructure this slide's content accordingly."
                        );
                        break;
                    case "Generate Summary Slide":
                        custom_built = ElrondAiService.build_slide_draft_prompt (
                            presentation, current_slide,
                            "Generate a concise executive summary slide with a punchy headline and 3-5 takeaway bullets."
                        );
                        break;
                }
            }

            submit_prompt_async.begin (prompt_text, custom_built.length > 0 ? custom_built : null);
        }

        private async void run_hardware_optimize_async () {
            if (is_busy) return;
            var target_session = active_session;
            active_request_id++;
            uint64 req_id = active_request_id;

            is_busy = true;
            set_streaming_ui (true);
            content_stack.set_visible_child_name ("chat");
            append_user_widget ("Hardware Optimize");

            var card = append_assistant_widget ("Probing GPU/Vulkan & local AI servers…", "Local compute diagnostics");
            scroll_to_bottom (true);

            var probe = yield engine_ctrl.ensure_hardware_probe_async (true);
            bool found_server = yield engine_ctrl.probe_servers_async ();

            double ram_gib = (double) probe.total_ram_mib / 1024.0;
            var sb = new StringBuilder ();
            sb.append ("**Hardware Compute Profile**\n");
            sb.append_printf ("- **Profile**: %s\n", probe.format_profile_badge ());
            sb.append_printf ("- **Memory & CPU**: %.1f GiB RAM · %d physical / %d logical cores\n",
                ram_gib, probe.physical_cores, probe.logical_cores);

            if (probe.selected_device != null) {
                sb.append_printf ("- **Selected GPU**: %s (%lld MiB VRAM)\n",
                    probe.selected_device.device_name, probe.selected_device.total_vram_mib);
            } else {
                sb.append ("- **Selected GPU**: None detected (using optimized multi-core CPU inference)\n");
            }

            if (found_server) {
                sb.append_printf ("\n**Local AI Server Detected**: %s (`%s`) at `%s`\n",
                    engine_ctrl.active_display_name, engine_ctrl.active_model_name, engine_ctrl.active_endpoint);
            } else {
                sb.append ("\n**Local AI Server**: No running server on ports 11434, 1234, 8081, or 8000. You can start managed `llama-server` or configure a provider in **Preferences → Elrond AI**.\n");
            }

            if (req_id == active_request_id && active_session == target_session) {
                ensure_inline_regexes ();
                card.finish_response (sb.str, cached_code_rx, cached_bold_rx);
                target_session.turns.add (new ElrondChatTurn ("user", "Hardware Optimize"));
                target_session.turns.add (new ElrondChatTurn ("assistant", sb.str));
                while (target_session.turns.size > 16) {
                    target_session.turns.remove_at (0);
                }
                is_busy = false;
                set_streaming_ui (false);
                refresh_model_pill ();
                refresh_context_meter ();
                scroll_to_bottom (false);
            }
        }

        private async void submit_prompt_async (string display_prompt, string? override_built_prompt) {
            if (is_busy) return;
            string prompt = display_prompt.strip ();
            if (prompt.length == 0) return;

            var target_session = active_session;
            active_request_id++;
            uint64 req_id = active_request_id;

            input_view.buffer.text = "";
            content_stack.set_visible_child_name ("chat");

            if (target_session.turns.size == 0) {
                string short_title = utf8_truncate (prompt, 24);
                target_session.title = short_title;
                session_btn.label = short_title;
                rebuild_session_list ();
            }

            var history_snapshot = new Gee.ArrayList<ElrondChatTurn> ();
            history_snapshot.add_all (target_session.turns);

            append_user_widget (prompt);
            auto_scroll_paused = false;
            scroll_to_bottom (true);

            is_busy = true;
            set_streaming_ui (true);
            var req_cancellable = new GLib.Cancellable ();
            cancellable = req_cancellable;

            string ctx_summary = "";
            string full_prompt;
            if (override_built_prompt != null) {
                full_prompt = override_built_prompt;
                ctx_summary = (presentation != null) ? "Presentation: %s".printf (presentation.title) : "Quick Slide Action";
            } else {
                full_prompt = assemble_prompt_with_context (prompt, out ctx_summary);
            }

            var assistant_card = append_assistant_widget ("Asking Elrond AI…", ctx_summary);
            scroll_to_bottom (false);

            string sys_prompt = "You are Elrond AI, a concise presentation and scientific writing copilot inside Belfalas. Return clean, presentation-ready text, speaker notes, or fenced code blocks without unnecessary filler.";

            try {
                string response = yield ai.chat_completion_with_history_async (
                    sys_prompt, full_prompt, history_snapshot, req_cancellable
                );
                if (req_id == active_request_id && active_session == target_session) {
                    ensure_inline_regexes ();
                    assistant_card.finish_response (response, cached_code_rx, cached_bold_rx);

                    target_session.turns.add (new ElrondChatTurn ("user", prompt));
                    target_session.turns.add (new ElrondChatTurn ("assistant", response));
                    while (target_session.turns.size > 16) {
                        target_session.turns.remove_at (0);
                    }
                }
            } catch (GLib.Error e) {
                if (req_id == active_request_id && active_session == target_session) {
                    ensure_inline_regexes ();
                    if (e is GLib.IOError.CANCELLED) {
                        assistant_card.finish_response ("*Generation cancelled.*", cached_code_rx, cached_bold_rx);
                    } else {
                        assistant_card.finish_response (
                            "**Elrond Error:** %s\n\nCheck your provider or local AI server in **Elrond AI Settings**.".printf (e.message),
                            cached_code_rx, cached_bold_rx
                        );
                    }
                }
            } finally {
                if (req_id == active_request_id) {
                    if (cancellable == req_cancellable) {
                        cancellable = null;
                    }
                    is_busy = false;
                    set_streaming_ui (false);
                    refresh_model_pill ();
                    refresh_context_meter ();
                    scroll_to_bottom (false);
                }
            }
        }

        private string assemble_prompt_with_context (string prompt, out string ctx_summary) {
            var sb = new GLib.StringBuilder ();
            var summary_parts = new Gee.ArrayList<string> ();

            if (presentation != null) {
                sb.append_printf ("Presentation Title: %s (%s)\n", presentation.title, presentation.engine.display_name ());
                summary_parts.add (presentation.title);
            }

            if (chip_slide.active && presentation != null && current_slide != null) {
                var slide_text = new GLib.StringBuilder ();
                foreach (var item in current_slide.items) {
                    if (item.item_type == CanvasItemType.TEXT && item.text.strip ().length > 0) {
                        slide_text.append (item.text.strip ()).append_c ('\n');
                    }
                }
                if (slide_text.len > 0) {
                    sb.append_printf ("\n[Current Slide Text]:\n%s\n", slide_text.str);
                    summary_parts.add ("Slide text");
                }
            }

            if (chip_notes.active && current_slide != null && current_slide.notes.strip ().length > 0) {
                sb.append_printf ("\n[Current Speaker Notes]:\n%s\n", current_slide.notes.strip ());
                summary_parts.add ("Speaker notes");
            }

            ctx_summary = summary_parts.size > 0 ? string.joinv (" · ", summary_parts.to_array ()) : "No slide context";
            sb.append_printf ("\n[Request]:\n%s", prompt);
            return sb.str;
        }

        private void refresh_context_meter () {
            if (ctx_meter_lbl == null) return;
            int chars = (input_view != null) ? input_view.buffer.text.length : 0;
            if (chip_slide != null && chip_slide.active && current_slide != null) {
                foreach (var item in current_slide.items) {
                    if (item.item_type == CanvasItemType.TEXT) chars += item.text.length;
                }
            }
            if (chip_notes != null && chip_notes.active && current_slide != null) {
                chars += current_slide.notes.length;
            }
            foreach (var t in active_session.turns) {
                chars += t.content.length;
            }
            int pct = ((chars * 100) / 16000).clamp (0, 100);
            ctx_meter_lbl.label = "%d%% ctx".printf (pct);
            ctx_meter_lbl.remove_css_class ("elrond-ctx-warn");
            ctx_meter_lbl.remove_css_class ("elrond-ctx-err");
            ctx_meter_lbl.add_css_class ("dim-label");
            if (pct > 90) {
                ctx_meter_lbl.remove_css_class ("dim-label");
                ctx_meter_lbl.add_css_class ("elrond-ctx-err");
            } else if (pct > 75) {
                ctx_meter_lbl.remove_css_class ("dim-label");
                ctx_meter_lbl.add_css_class ("elrond-ctx-warn");
            }
        }

        private void set_streaming_ui (bool streaming) {
            if (streaming) {
                primary_btn.icon_name = "media-playback-stop-symbolic";
                primary_btn.tooltip_text = "Stop Generation";
                primary_btn.remove_css_class ("suggested-action");
                primary_btn.add_css_class ("destructive-action");
            } else {
                primary_btn.icon_name = "go-up-symbolic";
                primary_btn.tooltip_text = "Send (Enter)";
                primary_btn.remove_css_class ("destructive-action");
                primary_btn.add_css_class ("suggested-action");
            }
        }

        private void rebuild_session_list () {
            if (session_list == null) return;
            session_list.remove_all ();
            string q = (session_search != null) ? session_search.text.strip ().down () : "";
            foreach (var sess in sessions) {
                if (q.length > 0 && !sess.title.down ().contains (q)) continue;
                var btn = new Gtk.Button.with_label (sess.title) {
                    css_classes = { "flat" },
                    halign = Gtk.Align.FILL
                };
                ElrondChatSession target = sess;
                btn.clicked.connect (() => {
                    switch_to_session (target);
                    session_popover.popdown ();
                });
                session_list.append (btn);
            }
        }

        private void switch_to_session (ElrondChatSession sess) {
            if (is_busy) {
                if (cancellable != null && !cancellable.is_cancelled ()) {
                    cancellable.cancel ();
                }
                cancellable = null;
                active_request_id++;
                is_busy = false;
                set_streaming_ui (false);
            }
            active_session = sess;
            session_btn.label = sess.title;
            clear_message_widgets ();
            if (sess.turns.size == 0) {
                content_stack.set_visible_child_name ("empty");
                refresh_context_meter ();
                return;
            }
            content_stack.set_visible_child_name ("chat");
            ensure_inline_regexes ();
            foreach (var turn in sess.turns) {
                if (turn.role == "user") {
                    append_user_widget (turn.content);
                } else {
                    var card = append_assistant_widget ("Done", "");
                    card.finish_response (turn.content, cached_code_rx, cached_bold_rx);
                }
            }
            refresh_context_meter ();
            scroll_to_bottom (true);
        }

        private void start_new_chat () {
            if (is_busy) {
                if (cancellable != null && !cancellable.is_cancelled ()) {
                    cancellable.cancel ();
                }
                cancellable = null;
                active_request_id++;
                is_busy = false;
                set_streaming_ui (false);
            }
            active_session = new ElrondChatSession ("Session %d".printf (sessions.size + 1));
            sessions.insert (0, active_session);
            session_btn.label = active_session.title;
            clear_message_widgets ();
            content_stack.set_visible_child_name ("empty");
            rebuild_session_list ();
            refresh_context_meter ();
        }

        private void clear_message_widgets () {
            if (message_list == null) return;
            Gtk.Widget? child = message_list.get_first_child ();
            while (child != null) {
                var next = child.get_next_sibling ();
                message_list.remove (child);
                child = next;
            }
        }

        private void append_user_widget (string text) {
            var msg = new ElrondPanelUserMessage (text);
            msg.copy_requested.connect (copy_to_clipboard);
            msg.edit_requested.connect ((t) => {
                input_view.buffer.text = t;
                input_view.grab_focus ();
            });
            message_list.append (msg);
        }

        private ElrondPanelAssistantCard append_assistant_widget (string status, string ctx_summary) {
            var card = new ElrondPanelAssistantCard (status, ctx_summary);
            card.insert_slide_requested.connect ((t) => insert_text_requested (t));
            card.apply_notes_requested.connect ((t) => apply_notes_requested (t));
            card.copy_requested.connect (copy_to_clipboard);
            card.delete_requested.connect ((target) => message_list.remove (target));
            card.regenerate_requested.connect (() => {
                if (!is_busy && active_session.turns.size >= 2) {
                    string last_user = active_session.turns.get (active_session.turns.size - 2).content;
                    submit_prompt_async.begin (last_user, null);
                }
            });
            message_list.append (card);
            return card;
        }

        private void copy_to_clipboard (string text) {
            var disp = Gdk.Display.get_default ();
            if (disp != null) {
                disp.get_clipboard ().set_text (text);
            }
        }

        private static void ensure_inline_regexes () {
            try {
                if (cached_code_rx == null) cached_code_rx = new GLib.Regex ("`([^`]+?)`");
                if (cached_bold_rx == null) cached_bold_rx = new GLib.Regex ("\\*\\*(.+?)\\*\\*");
            } catch (GLib.RegexError e) {}
        }

        private void scroll_to_bottom (bool force) {
            if (!force && auto_scroll_paused) return;
            if (scroll_idle_id != 0) return;
            scroll_idle_id = GLib.Idle.add (() => {
                scroll_idle_id = 0;
                if (scroller != null) {
                    var vadj = scroller.get_vadjustment ();
                    if (vadj != null) {
                        vadj.set_value (vadj.get_upper () - vadj.get_page_size ());
                    }
                }
                return GLib.Source.REMOVE;
            });
        }
    }
}
