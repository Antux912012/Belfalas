/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Widgets {

    private class PresenterOverlayWidget : Gtk.Widget {
        public bool laser_visible { get; set; default = false; }
        public double laser_nx { get; set; default = 0.5; }
        public double laser_ny { get; set; default = 0.5; }
        public double slide_aspect { get; set; default = 16.0 / 9.0; }

        private Gee.ArrayList<InkStroke> strokes = new Gee.ArrayList<InkStroke> ();
        private InkStroke? live_stroke = null;

        construct {
            hexpand = true;
            vexpand = true;
            can_target = false;
        }

        public void set_ink_strokes (Gee.ArrayList<InkStroke> list, InkStroke? live = null) {
            strokes.clear ();
            strokes.add_all (list);
            live_stroke = live;
            queue_draw ();
        }

        private void render_stroke (
            Gtk.Snapshot snapshot,
            InkStroke s,
            float fx,
            float fy,
            float fw,
            float fh
        ) {
            if (s.points.size == 0) return;

            Gdk.RGBA rgba;
            if (!Utils.parse_rgba (s.color_hex, out rgba)) {
                rgba = Gdk.RGBA () { red = 0.88f, green = 0.11f, blue = 0.14f, alpha = 1.0f };
            }
            rgba.alpha = s.is_highlighter ? 0.36f : 0.96f;

            float line_w = (float) Math.fmax (1.5, s.width * ((double) fw / 1280.0));
            if (s.points.size == 1) {
                var pt = s.points[0];
                float cx = fx + (float) (pt.nx * fw);
                float cy = fy + (float) (pt.ny * fh);
                float r = line_w * 0.5f;
                var dot_rect = Graphene.Rect () {
                    origin = Graphene.Point () { x = cx - r, y = cy - r },
                    size = Graphene.Size () { width = line_w, height = line_w }
                };
                snapshot.push_rounded_clip (Gsk.RoundedRect ().init_from_rect (dot_rect, r));
                snapshot.append_color (rgba, dot_rect);
                snapshot.pop ();
                return;
            }

            var pb = new Gsk.PathBuilder ();
            var first = s.points[0];
            pb.move_to (fx + (float) (first.nx * fw), fy + (float) (first.ny * fh));
            for (int i = 1; i < s.points.size; i++) {
                var p = s.points[i];
                pb.line_to (fx + (float) (p.nx * fw), fy + (float) (p.ny * fh));
            }
            var gsk_stroke = new Gsk.Stroke (line_w);
            gsk_stroke.set_line_cap (Gsk.LineCap.ROUND);
            gsk_stroke.set_line_join (Gsk.LineJoin.ROUND);
            snapshot.append_stroke (pb.to_path (), gsk_stroke, rgba);
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;

            double asp = (slide_aspect > 0.01) ? slide_aspect : (16.0 / 9.0);
            double scale = Math.fmin ((double) w / asp, (double) h);
            float fw = (float) (asp * scale);
            float fh = (float) scale;
            float fx = ((float) w - fw) * 0.5f;
            float fy = ((float) h - fh) * 0.5f;

            if (strokes.size > 0 || live_stroke != null) {
                var slide_rect = Graphene.Rect () {
                    origin = Graphene.Point () { x = fx, y = fy },
                    size = Graphene.Size () { width = fw, height = fh }
                };
                snapshot.push_clip (slide_rect);
                foreach (var s in strokes) {
                    render_stroke (snapshot, s, fx, fy, fw, fh);
                }
                if (live_stroke != null) {
                    render_stroke (snapshot, live_stroke, fx, fy, fw, fh);
                }
                snapshot.pop ();
            }

            if (laser_visible) {
                float px = fx + (float) (laser_nx.clamp (0.0, 1.0) * fw);
                float py = fy + (float) (laser_ny.clamp (0.0, 1.0) * fh);
                var dot_rect = Graphene.Rect () {
                    origin = Graphene.Point () { x = px - 6.0f, y = py - 6.0f },
                    size = Graphene.Size () { width = 12.0f, height = 12.0f }
                };
                snapshot.push_rounded_clip (Gsk.RoundedRect ().init_from_rect (dot_rect, 6.0f));
                snapshot.append_color (
                    Gdk.RGBA () { red = 0.95f, green = 0.15f, blue = 0.15f, alpha = 0.92f },
                    dot_rect
                );
                snapshot.pop ();
            }
        }
    }

    public class PresenterWindow : Adw.Window {
        public signal void next_requested ();
        public signal void prev_requested ();
        public signal void jump_to_slide_requested (int index);
        public signal void blackout_toggled ();
        public signal void whiteout_toggled ();
        public signal void laser_moved (double nx, double ny, bool visible);
        public signal void ink_stroke_started (InkStroke stroke);
        public signal void ink_stroke_updated (InkStroke stroke);
        public signal void ink_stroke_finished (InkStroke stroke);
        public signal void ink_undo_requested ();
        public signal void ink_clear_requested ();
        public signal void exit_requested ();
        public signal void swap_displays_requested ();

        private Gtk.Overlay cur_overlay;
        private Gtk.Picture current_picture;
        private PresenterOverlayWidget preview_overlay;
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
        private Gtk.ToggleButton pen_toggle;
        private Gtk.ToggleButton highlighter_toggle;
        private Gtk.MenuButton ink_color_btn;
        private bool syncing_tools = false;
        private string ink_color_hex = "#E01B24";
        private InkStroke? active_ink_stroke = null;
        private double last_ink_nx = -1.0;
        private double last_ink_ny = -1.0;

        private double slide_aspect = 16.0 / 9.0;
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

            // Middle: Current Slide + Right column (Next Slide)
            var panes = new Gtk.Paned (Gtk.Orientation.HORIZONTAL);
            panes.vexpand = true;
            panes.wide_handle = true;
            panes.shrink_start_child = true;
            panes.shrink_end_child = true;
            panes.resize_start_child = true;
            panes.resize_end_child = false;

            var current_col = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            current_col.hexpand = true;

            var cur_header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            var cur_lbl = new Gtk.Label ("Current Slide");
            cur_lbl.add_css_class ("heading");
            cur_lbl.hexpand = true;
            cur_lbl.xalign = 0.0f;
            cur_header.append (cur_lbl);

            // Annotation tools: Laser, Pen, Highlighter, Color, Undo Ink, Clear Ink
            var tools_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            tools_box.add_css_class ("linked");

            laser_toggle = new Gtk.ToggleButton ();
            laser_toggle.label = "Laser (L)";
            laser_toggle.tooltip_text = "Toggle Laser Pointer (L)";
            laser_toggle.toggled.connect (() => {
                if (syncing_tools) return;
                if (laser_toggle.active) {
                    syncing_tools = true;
                    pen_toggle.active = false;
                    highlighter_toggle.active = false;
                    syncing_tools = false;
                }
                update_overlay_cursor ();
                bool vis = laser_toggle.active && pad_hovered;
                laser_moved (pad_nx, pad_ny, vis);
                preview_overlay.laser_visible = vis;
                preview_overlay.queue_draw ();
            });
            tools_box.append (laser_toggle);

            pen_toggle = new Gtk.ToggleButton ();
            pen_toggle.label = "Pen";
            pen_toggle.tooltip_text = "Draw Freehand Ink";
            pen_toggle.toggled.connect (() => {
                if (syncing_tools) return;
                if (pen_toggle.active) {
                    syncing_tools = true;
                    laser_toggle.active = false;
                    highlighter_toggle.active = false;
                    syncing_tools = false;
                    laser_moved (pad_nx, pad_ny, false);
                    preview_overlay.laser_visible = false;
                    preview_overlay.queue_draw ();
                }
                update_overlay_cursor ();
            });
            tools_box.append (pen_toggle);

            highlighter_toggle = new Gtk.ToggleButton ();
            highlighter_toggle.label = "Highlight";
            highlighter_toggle.tooltip_text = "Highlight on Slide";
            highlighter_toggle.toggled.connect (() => {
                if (syncing_tools) return;
                if (highlighter_toggle.active) {
                    syncing_tools = true;
                    laser_toggle.active = false;
                    pen_toggle.active = false;
                    syncing_tools = false;
                    laser_moved (pad_nx, pad_ny, false);
                    preview_overlay.laser_visible = false;
                    preview_overlay.queue_draw ();
                }
                update_overlay_cursor ();
            });
            tools_box.append (highlighter_toggle);
            cur_header.append (tools_box);

            ink_color_btn = new Gtk.MenuButton ();
            ink_color_btn.label = "Color";
            ink_color_btn.tooltip_text = "Select Ink Color";
            ink_color_btn.popover = build_ink_color_popover ();
            cur_header.append (ink_color_btn);

            var undo_ink_btn = new Gtk.Button.from_icon_name ("edit-undo-symbolic");
            undo_ink_btn.tooltip_text = "Undo Ink Stroke";
            undo_ink_btn.clicked.connect (() => ink_undo_requested ());

            var clear_ink_btn = new Gtk.Button.from_icon_name ("edit-clear-all-symbolic");
            clear_ink_btn.tooltip_text = "Clear Ink on Slide";
            clear_ink_btn.clicked.connect (() => ink_clear_requested ());

            var ink_actions = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            ink_actions.add_css_class ("linked");
            ink_actions.append (undo_ink_btn);
            ink_actions.append (clear_ink_btn);
            cur_header.append (ink_actions);

            current_col.append (cur_header);

            var cur_frame = new Gtk.Frame (null);
            cur_frame.vexpand = true;
            cur_overlay = new Gtk.Overlay ();
            current_picture = new Gtk.Picture ();
            current_picture.content_fit = Gtk.ContentFit.CONTAIN;
            current_picture.can_shrink = true;
            cur_overlay.child = current_picture;

            preview_overlay = new PresenterOverlayWidget ();
            cur_overlay.add_overlay (preview_overlay);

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
                preview_overlay.laser_visible = false;
                preview_overlay.queue_draw ();
            });
            cur_overlay.add_controller (pad_motion);

            var ink_drag = new Gtk.GestureDrag ();
            ink_drag.set_button (Gdk.BUTTON_PRIMARY);
            ink_drag.drag_begin.connect ((x, y) => {
                if (!pen_toggle.active && !highlighter_toggle.active) return;
                ink_drag.set_state (Gtk.EventSequenceState.CLAIMED);
                double nx, ny;
                if (!normalize_pad_point (x, y, out nx, out ny)) return;

                bool is_hl = highlighter_toggle.active;
                active_ink_stroke = new InkStroke (ink_color_hex, is_hl ? 16.0 : 4.0, is_hl);
                active_ink_stroke.points.add (new InkPoint (nx, ny));
                last_ink_nx = nx;
                last_ink_ny = ny;
                ink_stroke_started (active_ink_stroke);
            });
            ink_drag.drag_update.connect ((ox, oy) => {
                if (active_ink_stroke == null) return;
                double sx, sy;
                ink_drag.get_start_point (out sx, out sy);
                double nx, ny;
                if (!normalize_pad_point (sx + ox, sy + oy, out nx, out ny)) return;

                double dx = nx - last_ink_nx;
                double dy = ny - last_ink_ny;
                if (dx * dx + dy * dy >= 0.000004) {
                    active_ink_stroke.points.add (new InkPoint (nx, ny));
                    last_ink_nx = nx;
                    last_ink_ny = ny;
                    ink_stroke_updated (active_ink_stroke);
                }
            });
            ink_drag.drag_end.connect ((ox, oy) => {
                if (active_ink_stroke == null) return;
                var finished = active_ink_stroke;
                active_ink_stroke = null;
                ink_stroke_finished (finished);
            });
            cur_overlay.add_controller (ink_drag);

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

        private Gtk.Popover build_ink_color_popover () {
            var pop = new Gtk.Popover ();
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            box.margin_top = 8;
            box.margin_bottom = 8;
            box.margin_start = 8;
            box.margin_end = 8;

            string[] colors = { "#E01B24", "#F6D32D", "#3584E4", "#2EC27E", "#FFFFFF" };
            string[] names = { "Red", "Yellow", "Blue", "Green", "White" };

            for (int i = 0; i < colors.length; i++) {
                string hex = colors[i];
                var btn = new Gtk.Button.with_label (names[i]);
                btn.clicked.connect (() => {
                    ink_color_hex = hex;
                    ink_color_btn.label = names[i];
                    pop.popdown ();
                });
                box.append (btn);
            }
            pop.child = box;
            return pop;
        }

        private void update_overlay_cursor () {
            if (pen_toggle.active || highlighter_toggle.active) {
                cur_overlay.set_cursor_from_name ("crosshair");
            } else {
                cur_overlay.set_cursor_from_name (null);
            }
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

        public void set_slide_aspect (double aspect) {
            slide_aspect = (aspect > 0.01) ? aspect : (16.0 / 9.0);
            preview_overlay.slide_aspect = slide_aspect;
            preview_overlay.queue_draw ();
        }

        public void set_ink_strokes (Gee.ArrayList<InkStroke> strokes, InkStroke? live_stroke = null) {
            preview_overlay.set_ink_strokes (strokes, live_stroke);
        }

        private double resolve_current_aspect () {
            if (current_picture.paintable != null) {
                int iw = current_picture.paintable.get_intrinsic_width ();
                int ih = current_picture.paintable.get_intrinsic_height ();
                if (iw > 0 && ih > 0) {
                    return (double) iw / (double) ih;
                }
            }
            return (slide_aspect > 0.01) ? slide_aspect : (16.0 / 9.0);
        }

        private bool normalize_pad_point (double x, double y, out double nx, out double ny) {
            nx = 0.5;
            ny = 0.5;
            int w = cur_overlay.get_width ();
            int h = cur_overlay.get_height ();
            if (w <= 0 || h <= 0) return false;

            double asp = resolve_current_aspect ();
            preview_overlay.slide_aspect = asp;
            double scale = Math.fmin ((double) w / asp, (double) h);
            double fit_w = asp * scale;
            double fit_h = scale;
            if (fit_w <= 0.5 || fit_h <= 0.5) return false;

            double fit_x = ((double) w - fit_w) * 0.5;
            double fit_y = ((double) h - fit_h) * 0.5;

            nx = ((x - fit_x) / fit_w).clamp (0.0, 1.0);
            ny = ((y - fit_y) / fit_h).clamp (0.0, 1.0);
            return true;
        }

        private void update_pad_coords (double x, double y) {
            double nx, ny;
            if (!normalize_pad_point (x, y, out nx, out ny)) return;
            pad_nx = nx;
            pad_ny = ny;
            preview_overlay.laser_nx = pad_nx;
            preview_overlay.laser_ny = pad_ny;
            bool vis = laser_toggle.active && pad_hovered;
            preview_overlay.laser_visible = vis;
            if (laser_toggle.active) {
                laser_moved (pad_nx, pad_ny, true);
            }
            preview_overlay.queue_draw ();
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
            if (current_paintable != null) {
                int iw = current_paintable.get_intrinsic_width ();
                int ih = current_paintable.get_intrinsic_height ();
                if (iw > 0 && ih > 0) {
                    set_slide_aspect ((double) iw / (double) ih);
                }
            }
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
