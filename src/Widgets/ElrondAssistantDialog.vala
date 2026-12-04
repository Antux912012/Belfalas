/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Widgets {

    public class ElrondAssistantDialog : Adw.Dialog {
        public signal void applied_to_slide (bool is_notes);
        public signal void open_preferences_requested ();

        private enum QuickAction {
            DRAFT_SLIDE,
            SPEAKER_NOTES,
            REFINE_CONTENT
        }

        private Presentation? presentation;
        private SlideModel? current_slide;
        private HistoryManager? history;
        private ElrondAiService ai;

        private QuickAction active_action = QuickAction.DRAFT_SLIDE;
        private GLib.Cancellable? active_cancellable = null;
        private bool is_closed_or_disposed = false;
        private ulong config_changed_id = 0;

        private Gtk.Label status_badge;
        private Gtk.ToggleButton draft_chip;
        private Gtk.ToggleButton notes_chip;
        private Gtk.ToggleButton refine_chip;
        private Gtk.TextView prompt_view;
        private Gtk.TextView response_view;
        private Gtk.Button send_btn;
        private Gtk.Button cancel_btn;
        private Gtk.Spinner spinner;
        private Gtk.Label error_label;
        private Gtk.CheckButton replace_active_check;
        private Gtk.Button insert_slide_btn;
        private Gtk.Button apply_notes_btn;

        public ElrondAssistantDialog (
            Presentation? presentation,
            SlideModel? current_slide,
            HistoryManager? history = null
        ) {
            Object (
                title: "Elrond AI",
                content_width: 620,
                content_height: 660
            );
            this.presentation = presentation;
            this.current_slide = current_slide;
            this.history = history;
            update_action_sensitivity ();
        }

        construct {
            ai = ElrondAiService.get_default ();

            var toolbar_view = new Adw.ToolbarView ();
            var header = new Adw.HeaderBar ();

            var prefs_btn = new Gtk.Button.from_icon_name ("emblem-system-symbolic");
            prefs_btn.tooltip_text = "Elrond AI Settings";
            prefs_btn.clicked.connect (() => {
                close ();
                open_preferences_requested ();
            });
            header.pack_end (prefs_btn);
            toolbar_view.add_top_bar (header);

            var body = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            body.margin_start = 16;
            body.margin_end = 16;
            body.margin_top = 12;
            body.margin_bottom = 16;

            // Header banner with Elrond emblem and provider/model status badge
            var hero_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            hero_box.valign = Gtk.Align.CENTER;

            var emblem = new Gtk.Image.from_resource ("/io/github/Antux912012/Belfalas/icons/ai-elrond.png");
            emblem.pixel_size = 44;
            hero_box.append (emblem);

            var title_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            title_box.hexpand = true;

            var heading = new Gtk.Label ("Elrond AI Assistant");
            heading.xalign = 0.0f;
            heading.add_css_class ("title-3");
            title_box.append (heading);

            var sub = new Gtk.Label ("Draft slides, speaker notes, and concise refinements");
            sub.xalign = 0.0f;
            sub.add_css_class ("dim-label");
            sub.add_css_class ("caption");
            title_box.append (sub);
            hero_box.append (title_box);

            status_badge = new Gtk.Label ("");
            status_badge.valign = Gtk.Align.CENTER;
            status_badge.add_css_class ("caption");
            status_badge.add_css_class ("accent");
            status_badge.ellipsize = Pango.EllipsizeMode.END;
            status_badge.max_width_chars = 28;
            hero_box.append (status_badge);

            body.append (hero_box);

            // Quick-action chips
            var chips_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            draft_chip = new Gtk.ToggleButton.with_label ("Draft Slide");
            draft_chip.active = true;
            draft_chip.add_css_class ("pill");

            notes_chip = new Gtk.ToggleButton.with_label ("Speaker Notes");
            notes_chip.group = draft_chip;
            notes_chip.add_css_class ("pill");

            refine_chip = new Gtk.ToggleButton.with_label ("Refine Content");
            refine_chip.group = draft_chip;
            refine_chip.add_css_class ("pill");

            draft_chip.toggled.connect (() => {
                if (draft_chip.active) {
                    active_action = QuickAction.DRAFT_SLIDE;
                    if (replace_active_check != null) replace_active_check.active = false;
                }
            });
            notes_chip.toggled.connect (() => {
                if (notes_chip.active) active_action = QuickAction.SPEAKER_NOTES;
            });
            refine_chip.toggled.connect (() => {
                if (refine_chip.active) {
                    active_action = QuickAction.REFINE_CONTENT;
                    if (replace_active_check != null) replace_active_check.active = true;
                }
            });

            chips_box.append (draft_chip);
            chips_box.append (notes_chip);
            chips_box.append (refine_chip);
            body.append (chips_box);

            // Prompt input
            var prompt_label = new Gtk.Label ("Prompt / Topic");
            prompt_label.xalign = 0.0f;
            prompt_label.add_css_class ("heading");
            body.append (prompt_label);

            prompt_view = new Gtk.TextView ();
            prompt_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            prompt_view.top_margin = 8;
            prompt_view.bottom_margin = 8;
            prompt_view.left_margin = 10;
            prompt_view.right_margin = 10;

            var prompt_scroll = new Gtk.ScrolledWindow ();
            prompt_scroll.min_content_height = 84;
            prompt_scroll.max_content_height = 120;
            prompt_scroll.child = prompt_view;

            var prompt_frame = new Gtk.Frame (null);
            prompt_frame.child = prompt_scroll;
            body.append (prompt_frame);

            // Send / Cancel row
            var send_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            spinner = new Gtk.Spinner ();
            spinner.visible = false;
            send_row.append (spinner);

            error_label = new Gtk.Label ("");
            error_label.xalign = 0.0f;
            error_label.hexpand = true;
            error_label.wrap = true;
            error_label.add_css_class ("error");
            error_label.add_css_class ("caption");
            error_label.visible = false;
            send_row.append (error_label);

            var spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            spacer.hexpand = true;
            send_row.append (spacer);

            cancel_btn = new Gtk.Button.with_label ("Cancel");
            cancel_btn.visible = false;
            cancel_btn.clicked.connect (() => {
                if (active_cancellable != null) {
                    active_cancellable.cancel ();
                }
            });
            send_row.append (cancel_btn);

            send_btn = new Gtk.Button.with_label ("Ask Elrond");
            send_btn.add_css_class ("suggested-action");
            send_btn.clicked.connect (() => run_prompt ());
            send_row.append (send_btn);
            body.append (send_row);

            // Response preview
            var resp_label = new Gtk.Label ("Response Preview");
            resp_label.xalign = 0.0f;
            resp_label.add_css_class ("heading");
            body.append (resp_label);

            response_view = new Gtk.TextView ();
            response_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            response_view.top_margin = 8;
            response_view.bottom_margin = 8;
            response_view.left_margin = 10;
            response_view.right_margin = 10;
            response_view.buffer.changed.connect (() => update_action_sensitivity ());

            var resp_scroll = new Gtk.ScrolledWindow ();
            resp_scroll.vexpand = true;
            resp_scroll.min_content_height = 180;
            resp_scroll.child = response_view;

            var resp_frame = new Gtk.Frame (null);
            resp_frame.vexpand = true;
            resp_frame.child = resp_scroll;
            body.append (resp_frame);

            // Bottom apply buttons
            var apply_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);

            replace_active_check = new Gtk.CheckButton.with_label ("Replace active slide");
            replace_active_check.hexpand = true;
            replace_active_check.halign = Gtk.Align.START;
            replace_active_check.toggled.connect (() => {
                if (insert_slide_btn != null) {
                    insert_slide_btn.label = replace_active_check.active ? "Replace Slide" : "Insert into Slide";
                }
            });

            apply_notes_btn = new Gtk.Button.with_label ("Apply to Notes");
            apply_notes_btn.clicked.connect (() => {
                if (presentation == null) return;
                string txt = response_view.buffer.text.strip ();
                if (txt.length == 0) return;
                ElrondAiService.apply_ai_notes_to_presentation (presentation, current_slide, txt);
                applied_to_slide (true);
                close ();
            });

            insert_slide_btn = new Gtk.Button.with_label ("Insert into Slide");
            insert_slide_btn.add_css_class ("suggested-action");
            insert_slide_btn.clicked.connect (() => {
                if (presentation == null) return;
                string txt = response_view.buffer.text.strip ();
                if (txt.length == 0) return;
                ElrondAiService.apply_ai_response_to_presentation (
                    presentation,
                    current_slide,
                    txt,
                    history,
                    replace_active_check.active
                );
                applied_to_slide (false);
                close ();
            });

            apply_row.append (replace_active_check);
            apply_row.append (apply_notes_btn);
            apply_row.append (insert_slide_btn);
            body.append (apply_row);

            toolbar_view.content = body;
            this.child = toolbar_view;

            config_changed_id = ai.config_changed.connect (refresh_status_badge);
            refresh_status_badge ();
            update_action_sensitivity ();
        }

        private void refresh_status_badge () {
            if (is_closed_or_disposed || status_badge == null) return;
            var prov = ai.active_provider;
            string model = ai.get_model_for (prov);
            status_badge.label = "%s · %s".printf (prov.get_display_name (), model);
        }

        private void update_action_sensitivity () {
            if (is_closed_or_disposed || insert_slide_btn == null || apply_notes_btn == null) return;
            bool has_text = response_view.buffer.text.strip ().length > 0;
            bool has_pres = (presentation != null);
            insert_slide_btn.sensitive = has_text && has_pres;
            apply_notes_btn.sensitive = has_text && has_pres;
        }

        private void set_busy (bool busy) {
            if (is_closed_or_disposed) return;
            send_btn.sensitive = !busy;
            cancel_btn.visible = busy;
            spinner.visible = busy;
            spinner.spinning = busy;
        }

        private void run_prompt () {
            if (is_closed_or_disposed) return;
            string user_input = prompt_view.buffer.text.strip ();
            if (user_input.length == 0 && active_action == QuickAction.DRAFT_SLIDE) {
                error_label.label = "Enter a topic or instruction first.";
                error_label.visible = true;
                return;
            }

            error_label.visible = false;
            set_busy (true);

            string sys_prompt = "You are Elrond AI, a concise presentation assistant inside Belfalas. Return only the requested slide or speaker-note content without conversational filler.";
            string built_prompt;

            if (presentation != null) {
                switch (active_action) {
                    case QuickAction.SPEAKER_NOTES:
                        built_prompt = ElrondAiService.build_speaker_notes_prompt (presentation, current_slide, user_input);
                        break;
                    case QuickAction.REFINE_CONTENT:
                        built_prompt = ElrondAiService.build_refine_prompt (presentation, current_slide, user_input);
                        break;
                    default:
                        built_prompt = ElrondAiService.build_slide_draft_prompt (presentation, current_slide, user_input);
                        break;
                }
            } else {
                built_prompt = user_input;
            }

            if (active_cancellable != null) {
                active_cancellable.cancel ();
            }
            active_cancellable = new GLib.Cancellable ();

            ai.chat_completion_async.begin (sys_prompt, built_prompt, active_cancellable, (obj, res) => {
                if (is_closed_or_disposed) {
                    try {
                        ai.chat_completion_async.end (res);
                    } catch (GLib.Error e) {
                        // Ignore errors after dialog closed/disposed
                    }
                    return;
                }
                set_busy (false);
                try {
                    string reply = ai.chat_completion_async.end (res);
                    response_view.buffer.text = reply;
                    update_action_sensitivity ();
                } catch (GLib.Error e) {
                    if (!(e is GLib.IOError.CANCELLED)) {
                        error_label.label = e.message;
                        error_label.visible = true;
                    }
                }
            });
        }

        public override void closed () {
            is_closed_or_disposed = true;
            if (active_cancellable != null) {
                active_cancellable.cancel ();
                active_cancellable = null;
            }
            base.closed ();
        }

        public override void dispose () {
            is_closed_or_disposed = true;
            if (active_cancellable != null) {
                active_cancellable.cancel ();
                active_cancellable = null;
            }
            if (config_changed_id != 0 && ai != null) {
                ai.disconnect (config_changed_id);
                config_changed_id = 0;
            }
            base.dispose ();
        }
    }
}
