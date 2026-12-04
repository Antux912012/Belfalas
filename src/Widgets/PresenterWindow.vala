/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Widgets {

    public class PresenterWindow : Adw.Window {
        public signal void next_requested ();
        public signal void prev_requested ();
        public signal void jump_to_slide_requested (int index);
        public signal void blackout_toggled ();
        public signal void whiteout_toggled ();
        public signal void laser_moved (double nx, double ny, bool visible);
        public signal void exit_requested ();
        public signal void swap_displays_requested ();

        private Gtk.Overlay cur_overlay;
        private Gtk.Picture current_picture;
        private Gtk.DrawingArea laser_preview_overlay;
        private Gtk.Picture next_picture;
        private Gtk.Label slide_counter_lbl;
        private Gtk.Button swap_btn;

        private Gtk.Label elapsed_lbl;
        private Gtk.Label wall_clock_lbl;
        private Gtk.ProgressBar pacing_bar;
        private Gtk.Button pause_btn;
        private bool timer_running = true;
        private int elapsed_seconds = 0;
        private uint timer_source = 0;

        private Gtk.TextView notes_view;
        private Gtk.CssProvider? notes_css = null;
        private int notes_font_pt = 16;

        private Gtk.MenuButton jump_btn;
        private Gtk.FlowBox jump_flow;
        private Gtk.Popover jump_popover;
        private int total_slide_count = 0;

        private Gtk.ToggleButton blackout_btn;
        private Gtk.ToggleButton whiteout_btn;
        private bool syncing_blank = false;

        private Gtk.ToggleButton laser_toggle;
        private double pad_nx = 0.5;
        private double pad_ny = 0.5;
        private bool pad_hovered = false;

        public PresenterWindow (Gtk.Application app) {
            Object (
                application: app,
                title: "Presenter View",
                default_width: 960,
                default_height: 640
            );
        }

        construct {
            var toolbar_view = new Adw.ToolbarView ();
            var header = new Adw.HeaderBar ();

            var prev_btn = new Gtk.Button.from_icon_name ("go-previous-symbolic");
            prev_btn.tooltip_text = "Previous Slide";
            prev_btn.clicked.connect (() => prev_requested ());

            var next_btn = new Gtk.Button.from_icon_name ("go-next-symbolic");
            next_btn.tooltip_text = "Next Slide";
            next_btn.clicked.connect (() => next_requested ());

            var nav_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            nav_box.add_css_class ("linked");
            nav_box.append (prev_btn);
            nav_box.append (next_btn);
            header.pack_start (nav_box);

            slide_counter_lbl = new Gtk.Label ("Slide 1 / 1");
            slide_counter_lbl.add_css_class ("heading");
            header.title_widget = slide_counter_lbl;

            jump_btn = new Gtk.MenuButton ();
            jump_btn.label = "Jump";
            jump_btn.tooltip_text = "Jump to Slide (G)";
            jump_popover = new Gtk.Popover ();
            var jump_scroll = new Gtk.ScrolledWindow ();
            jump_scroll.set_min_content_width (280);
            jump_scroll.set_max_content_height (260);
            jump_scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            jump_flow = new Gtk.FlowBox ();
            jump_flow.selection_mode = Gtk.SelectionMode.NONE;
            jump_flow.min_children_per_line = 3;
            jump_flow.max_children_per_line = 5;
            jump_flow.row_spacing = 6;
            jump_flow.column_spacing = 6;
            jump_flow.margin_top = 8;
            jump_flow.margin_bottom = 8;
            jump_flow.margin_start = 8;
            jump_flow.margin_end = 8;
            jump_scroll.child = jump_flow;
            jump_popover.child = jump_scroll;
            jump_btn.popover = jump_popover;
            header.pack_start (jump_btn);

            blackout_btn = new Gtk.ToggleButton.with_label ("Black");
            blackout_btn.tooltip_text = "Blackout Screen (B)";
            blackout_btn.toggled.connect (() => {
                if (!syncing_blank) blackout_toggled ();
            });
            header.pack_end (blackout_btn);

            whiteout_btn = new Gtk.ToggleButton.with_label ("White");
            whiteout_btn.tooltip_text = "Whiteout Screen (W)";
            whiteout_btn.toggled.connect (() => {
                if (!syncing_blank) whiteout_toggled ();
            });
            header.pack_end (whiteout_btn);

            var end_btn = new Gtk.Button.with_label ("End Show");
            end_btn.add_css_class ("destructive-action");
            end_btn.clicked.connect (() => exit_requested ());
            header.pack_end (end_btn);

            swap_btn = new Gtk.Button.from_icon_name ("object-flip-horizontal-symbolic");
            swap_btn.tooltip_text = "Swap Audience & Presenter Displays";
            swap_btn.clicked.connect (() => swap_displays_requested ());
            swap_btn.visible = false;
            header.pack_end (swap_btn);

            toolbar_view.add_top_bar (header);

            // Main content grid
            var main_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            main_box.margin_top = 12;
            main_box.margin_bottom = 12;
            main_box.margin_start = 16;
            main_box.margin_end = 16;

            // Top bar: Timer + Wall Clock + Pacing
            var clock_bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 16);
            clock_bar.add_css_class ("card");
            clock_bar.margin_bottom = 4;

            var timer_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            timer_box.margin_top = 8;
            timer_box.margin_bottom = 8;
            timer_box.margin_start = 12;
            timer_box.margin_end = 12;
            timer_box.hexpand = true;

            elapsed_lbl = new Gtk.Label ("00:00:00");
            elapsed_lbl.add_css_class ("title-1");
            elapsed_lbl.add_css_class ("belfalas-presenter-clock");
            timer_box.append (elapsed_lbl);

            pause_btn = new Gtk.Button.from_icon_name ("media-playback-pause-symbolic");
            pause_btn.tooltip_text = "Pause / Resume Timer";
            pause_btn.valign = Gtk.Align.CENTER;
            pause_btn.clicked.connect (() => {
                timer_running = !timer_running;
                pause_btn.icon_name = timer_running ? "media-playback-pause-symbolic" : "media-playback-start-symbolic";
            });
            timer_box.append (pause_btn);

            var reset_btn = new Gtk.Button.from_icon_name ("view-refresh-symbolic");
            reset_btn.tooltip_text = "Reset Timer";
            reset_btn.valign = Gtk.Align.CENTER;
            reset_btn.clicked.connect (() => {
                elapsed_seconds = 0;
                update_timer_ui ();
            });
            timer_box.append (reset_btn);

            pacing_bar = new Gtk.ProgressBar ();
            pacing_bar.hexpand = true;
            pacing_bar.valign = Gtk.Align.CENTER;
            pacing_bar.show_text = true;
            timer_box.append (pacing_bar);

            wall_clock_lbl = new Gtk.Label ("");
            wall_clock_lbl.add_css_class ("title-2");
            wall_clock_lbl.add_css_class ("dim-label");
            wall_clock_lbl.add_css_class ("belfalas-presenter-clock");
            timer_box.append (wall_clock_lbl);

            clock_bar.append (timer_box);
            main_box.append (clock_bar);

            // Middle: Current Slide + Right column (Next Slide + Laser Pad)
            var panes = new Gtk.Paned (Gtk.Orientation.HORIZONTAL);
            panes.vexpand = true;
            panes.wide_handle = true;
            panes.shrink_start_child = true;
            panes.shrink_end_child = true;
            panes.resize_start_child = true;
            panes.resize_end_child = false;

            var current_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            current_col.hexpand = true;

            var cur_header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var cur_lbl = new Gtk.Label ("Current Slide");
            cur_lbl.add_css_class ("heading");
            cur_lbl.hexpand = true;
            cur_lbl.xalign = 0.0f;
            laser_toggle = new Gtk.ToggleButton ();
            laser_toggle.label = "Laser (L)";
            laser_toggle.tooltip_text = "Toggle Laser Pointer on Current Slide (L)";
            laser_toggle.toggled.connect (() => {
                laser_moved (pad_nx, pad_ny, laser_toggle.active && pad_hovered);
                laser_preview_overlay.queue_draw ();
            });
            cur_header.append (cur_lbl);
            cur_header.append (laser_toggle);
            current_col.append (cur_header);

            var cur_frame = new Gtk.Frame (null);
            cur_frame.vexpand = true;
            cur_overlay = new Gtk.Overlay ();
            current_picture = new Gtk.Picture ();
            current_picture.content_fit = Gtk.ContentFit.CONTAIN;
            current_picture.can_shrink = true;
            cur_overlay.child = current_picture;

            laser_preview_overlay = new Gtk.DrawingArea ();
            laser_preview_overlay.hexpand = true;
            laser_preview_overlay.vexpand = true;
            laser_preview_overlay.can_target = false;
            laser_preview_overlay.set_draw_func ((area, cr, w, h) => {
                if (laser_toggle.active && pad_hovered) {
                    cr.set_source_rgba (0.95, 0.15, 0.15, 0.9);
                    cr.arc (pad_nx * w, pad_ny * h, 6.0, 0, 2.0 * Math.PI);
                    cr.fill ();
                }
            });
            cur_overlay.add_overlay (laser_preview_overlay);

            var pad_motion = new Gtk.EventControllerMotion ();
            pad_motion.enter.connect ((x, y) => {
                pad_hovered = true;
                update_pad_coords (x, y);
            });
            pad_motion.motion.connect ((x, y) => {
                pad_hovered = true;
                update_pad_coords (x, y);
            });
            pad_motion.leave.connect (() => {
                pad_hovered = false;
                laser_moved (pad_nx, pad_ny, false);
                laser_preview_overlay.queue_draw ();
            });
            cur_overlay.add_controller (pad_motion);

            cur_frame.child = cur_overlay;
            current_col.append (cur_frame);
            panes.start_child = current_col;

            var side_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            side_col.margin_start = 8;

            var next_lbl = new Gtk.Label ("Next Slide");
            next_lbl.add_css_class ("heading");
            next_lbl.xalign = 0.0f;
            side_col.append (next_lbl);

            var next_frame = new Gtk.Frame (null);
            next_frame.vexpand = true;
            next_picture = new Gtk.Picture ();
            next_picture.content_fit = Gtk.ContentFit.CONTAIN;
            next_picture.can_shrink = true;
            next_frame.child = next_picture;
            side_col.append (next_frame);

            var side_scroll = new Gtk.ScrolledWindow ();
            side_scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            side_scroll.vscrollbar_policy = Gtk.PolicyType.AUTOMATIC;
            side_scroll.propagate_natural_width = false;
            side_scroll.child = side_col;
            panes.end_child = side_scroll;
            main_box.append (panes);

            var bp = new Adw.Breakpoint (Adw.BreakpointCondition.parse ("max-width: 720sp"));
            bp.add_setter (panes, "orientation", Gtk.Orientation.VERTICAL);
            add_breakpoint (bp);

            // Bottom: Read-only zoomable Speaker Notes
            var notes_header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var notes_lbl = new Gtk.Label ("Speaker Notes");
            notes_lbl.add_css_class ("heading");
            notes_lbl.hexpand = true;
            notes_lbl.xalign = 0.0f;
            notes_header.append (notes_lbl);

            var zoom_out_btn = new Gtk.Button.with_label ("−");
            zoom_out_btn.tooltip_text = "Decrease Notes Font Size";
            zoom_out_btn.clicked.connect (() => {
                notes_font_pt = (notes_font_pt - 2).clamp (11, 34);
                apply_notes_font ();
            });
            var zoom_in_btn = new Gtk.Button.with_label ("+");
            zoom_in_btn.tooltip_text = "Increase Notes Font Size";
            zoom_in_btn.clicked.connect (() => {
                notes_font_pt = (notes_font_pt + 2).clamp (11, 34);
                apply_notes_font ();
            });
            var zoom_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            zoom_box.add_css_class ("linked");
            zoom_box.append (zoom_out_btn);
            zoom_box.append (zoom_in_btn);
            notes_header.append (zoom_box);
            main_box.append (notes_header);

            var notes_scroll = new Gtk.ScrolledWindow ();
            notes_scroll.set_min_content_height (80);
            notes_scroll.hscrollbar_policy = Gtk.PolicyType.NEVER;
            notes_view = new Gtk.TextView ();
            notes_view.editable = false;
            notes_view.cursor_visible = false;
            notes_view.wrap_mode = Gtk.WrapMode.WORD_CHAR;
            notes_view.top_margin = 8;
            notes_view.bottom_margin = 8;
            notes_view.left_margin = 12;
            notes_view.right_margin = 12;
            notes_view.add_css_class ("card");
            notes_view.add_css_class ("presenter-notes");

            notes_css = new Gtk.CssProvider ();
            var disp = Gdk.Display.get_default ();
            if (disp != null) {
                Gtk.StyleContext.add_provider_for_display (
                    disp,
                    notes_css,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
                );
            }
            apply_notes_font ();

            notes_scroll.child = notes_view;
            main_box.append (notes_scroll);

            toolbar_view.content = main_box;
            this.content = toolbar_view;

            // Keybindings (BUBBLE phase so focused buttons/textviews handle Space/Return first)
            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.propagation_phase = Gtk.PropagationPhase.BUBBLE;
            key_ctrl.key_pressed.connect (on_key_pressed);
            ((Gtk.Widget) this).add_controller (key_ctrl);

            update_timer_ui ();
            timer_source = GLib.Timeout.add_seconds (1, () => {
                if (timer_running) {
                    elapsed_seconds++;
                }
                update_timer_ui ();
                return GLib.Source.CONTINUE;
            });

            close_request.connect (() => {
                stop_timer ();
                exit_requested ();
                return false;
            });
        }

        private void stop_timer () {
            if (timer_source != 0) {
                GLib.Source.remove (timer_source);
                timer_source = 0;
            }
        }

        public override void dispose () {
            stop_timer ();
            if (notes_css != null) {
                var disp = Gdk.Display.get_default ();
                if (disp != null) {
                    Gtk.StyleContext.remove_provider_for_display (disp, notes_css);
                }
                notes_css = null;
            }
            base.dispose ();
        }

        public void set_can_swap_displays (bool can_swap) {
            if (swap_btn != null) {
                swap_btn.visible = can_swap;
            }
        }

        private void update_pad_coords (double x, double y) {
            int w = cur_overlay.get_width ();
            int h = cur_overlay.get_height ();
            if (w <= 0 || h <= 0) return;
            pad_nx = (x / (double) w).clamp (0.0, 1.0);
            pad_ny = (y / (double) h).clamp (0.0, 1.0);
            if (laser_toggle.active) {
                laser_moved (pad_nx, pad_ny, true);
            }
            laser_preview_overlay.queue_draw ();
        }

        private void apply_notes_font () {
            if (notes_css == null) return;
            string css = "textview.presenter-notes { font-size: %dpt; }".printf (notes_font_pt);
            notes_css.load_from_string (css);
        }

        private void update_timer_ui () {
            elapsed_lbl.label = Utils.format_elapsed_seconds (elapsed_seconds);

            var now = new GLib.DateTime.now_local ();
            wall_clock_lbl.label = now.format ("%H:%M");

            int target_min = Belfalas.Services.Settings.get_default ().presenter_target_minutes;
            if (target_min > 0) {
                pacing_bar.visible = true;
                double target_sec = (double) target_min * 60.0;
                double frac = ((double) elapsed_seconds / target_sec).clamp (0.0, 1.0);
                pacing_bar.fraction = frac;
                if (elapsed_seconds > (int) target_sec) {
                    if (!pacing_bar.has_css_class ("overtime")) pacing_bar.add_css_class ("overtime");
                    if (!elapsed_lbl.has_css_class ("overtime")) elapsed_lbl.add_css_class ("overtime");
                    int over_min = ((elapsed_seconds - (int) target_sec) + 59) / 60;
                    pacing_bar.text = "%d / %d min (+%d min overtime)".printf (elapsed_seconds / 60, target_min, over_min);
                } else {
                    if (pacing_bar.has_css_class ("overtime")) pacing_bar.remove_css_class ("overtime");
                    if (elapsed_lbl.has_css_class ("overtime")) elapsed_lbl.remove_css_class ("overtime");
                    pacing_bar.text = "%d / %d min".printf (elapsed_seconds / 60, target_min);
                }
            } else {
                pacing_bar.visible = false;
                if (elapsed_lbl.has_css_class ("overtime")) elapsed_lbl.remove_css_class ("overtime");
            }
        }

        private bool on_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
            var focus_w = get_focus ();
            if (focus_w is Gtk.Button || focus_w is Gtk.TextView || focus_w is Gtk.Editable) {
                if (keyval == Gdk.Key.space || keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter) {
                    return false;
                }
            }
            switch (keyval) {
                case Gdk.Key.Right:
                case Gdk.Key.Down:
                case Gdk.Key.space:
                case Gdk.Key.Return:
                case Gdk.Key.KP_Enter:
                case Gdk.Key.Page_Down:
                case Gdk.Key.n:
                case Gdk.Key.N:
                    next_requested ();
                    return true;
                case Gdk.Key.Left:
                case Gdk.Key.Up:
                case Gdk.Key.Page_Up:
                case Gdk.Key.BackSpace:
                case Gdk.Key.p:
                case Gdk.Key.P:
                    prev_requested ();
                    return true;
                case Gdk.Key.Home:
                    jump_to_slide_requested (0);
                    return true;
                case Gdk.Key.End:
                    jump_to_slide_requested (total_slide_count > 0 ? total_slide_count - 1 : 0);
                    return true;
                case Gdk.Key.b:
                case Gdk.Key.B:
                case Gdk.Key.period:
                    blackout_toggled ();
                    return true;
                case Gdk.Key.w:
                case Gdk.Key.W:
                case Gdk.Key.comma:
                    whiteout_toggled ();
                    return true;
                case Gdk.Key.l:
                case Gdk.Key.L:
                    laser_toggle.active = !laser_toggle.active;
                    return true;
                case Gdk.Key.g:
                case Gdk.Key.G:
                    jump_popover.popup ();
                    return true;
                case Gdk.Key.Escape:
                    if (jump_popover.visible) {
                        jump_popover.popdown ();
                    } else {
                        exit_requested ();
                    }
                    return true;
                default:
                    return false;
            }
        }

        public void set_previews (Gdk.Paintable? current_paintable, Gdk.Paintable? next_paintable) {
            current_picture.paintable = current_paintable;
            next_picture.paintable = next_paintable;
        }

        public void set_slide_info (int current_index, int total_slides, string notes_text) {
            int safe_total = (total_slides < 1) ? 1 : total_slides;
            slide_counter_lbl.label = "Slide %d / %d".printf (current_index + 1, safe_total);
            notes_view.buffer.text = notes_text;

            if (total_slide_count != safe_total) {
                total_slide_count = safe_total;
                rebuild_jump_grid ();
            }
        }

        public void sync_laser_toggle (bool active) {
            laser_toggle.active = active;
        }

        public void sync_blank_mode (ScreenBlankMode mode) {
            syncing_blank = true;
            blackout_btn.active = (mode == ScreenBlankMode.BLACKOUT);
            whiteout_btn.active = (mode == ScreenBlankMode.WHITEOUT);
            syncing_blank = false;
        }

        private void rebuild_jump_grid () {
            while (jump_flow.get_first_child () != null) {
                jump_flow.remove (jump_flow.get_first_child ());
            }
            for (int i = 0; i < total_slide_count; i++) {
                var btn = new Gtk.Button.with_label ("%d".printf (i + 1));
                int target = i;
                btn.clicked.connect (() => {
                    jump_popover.popdown ();
                    jump_to_slide_requested (target);
                });
                jump_flow.append (btn);
            }
        }
    }
}
