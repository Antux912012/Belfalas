/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Widgets {

    public enum ScreenBlankMode {
        NORMAL,
        BLACKOUT,
        WHITEOUT
    }

    public class AudienceWindow : Gtk.Window {
        public signal void next_requested ();
        public signal void prev_requested ();
        public signal void first_requested ();
        public signal void last_requested ();
        public signal void exit_requested ();
        public signal void blank_mode_changed (ScreenBlankMode mode);
        public signal void laser_toggled (bool active);

        private Gtk.Overlay root_overlay;
        private Gtk.Stack slide_stack;
        private Gtk.Box slot_a;
        private Gtk.Box slot_b;
        private bool using_slot_a = true;

        private Gtk.DrawingArea blank_overlay;
        private Gtk.DrawingArea laser_overlay;

        private ScreenBlankMode blank_mode = ScreenBlankMode.NORMAL;
        private bool laser_active = false;
        private double laser_nx = 0.5;
        private double laser_ny = 0.5;

        private uint idle_cursor_source = 0;
        private uint inhibit_cookie = 0;

        public AudienceWindow (Gtk.Application app, Gdk.Monitor? target_monitor = null) {
            Object (
                application: app,
                title: "Belfalas Presentation",
                decorated: false
            );

            add_css_class ("belfalas-audience-window");

            if (target_monitor != null) {
                fullscreen_on_monitor (target_monitor);
            } else {
                fullscreen ();
            }
        }

        construct {
            root_overlay = new Gtk.Overlay ();

            slide_stack = new Gtk.Stack ();
            slide_stack.hexpand = true;
            slide_stack.vexpand = true;
            slide_stack.transition_duration = 250;

            slot_a = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            slot_a.hexpand = true;
            slot_a.vexpand = true;

            slot_b = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            slot_b.hexpand = true;
            slot_b.vexpand = true;

            slide_stack.add_named (slot_a, "a");
            slide_stack.add_named (slot_b, "b");
            slide_stack.visible_child_name = "a";

            root_overlay.child = slide_stack;

            // Blackout / Whiteout overlay
            blank_overlay = new Gtk.DrawingArea ();
            blank_overlay.hexpand = true;
            blank_overlay.vexpand = true;
            blank_overlay.can_target = false;
            blank_overlay.visible = false;
            blank_overlay.set_draw_func ((area, cr, w, h) => {
                if (blank_mode == ScreenBlankMode.BLACKOUT) {
                    cr.set_source_rgb (0.0, 0.0, 0.0);
                } else {
                    cr.set_source_rgb (1.0, 1.0, 1.0);
                }
                cr.rectangle (0, 0, w, h);
                cr.fill ();
            });
            root_overlay.add_overlay (blank_overlay);

            // Non-interactive laser dot overlay (Haswell-friendly)
            laser_overlay = new Gtk.DrawingArea ();
            laser_overlay.hexpand = true;
            laser_overlay.vexpand = true;
            laser_overlay.can_target = false;
            laser_overlay.visible = false;
            laser_overlay.set_draw_func ((area, cr, w, h) => {
                if (!laser_active) return;
                double px = laser_nx.clamp (0.0, 1.0) * w;
                double py = laser_ny.clamp (0.0, 1.0) * h;

                cr.set_source_rgba (0.95, 0.12, 0.12, 0.30);
                cr.arc (px, py, 12.0, 0, 2.0 * Math.PI);
                cr.fill ();

                cr.set_source_rgba (0.98, 0.15, 0.15, 0.95);
                cr.arc (px, py, 6.0, 0, 2.0 * Math.PI);
                cr.fill ();
            });
            root_overlay.add_overlay (laser_overlay);

            this.child = root_overlay;

            // CAPTURE-phase key controller
            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.propagation_phase = Gtk.PropagationPhase.CAPTURE;
            key_ctrl.key_pressed.connect (on_key_pressed);
            ((Gtk.Widget) this).add_controller (key_ctrl);

            // 3s idle cursor hide
            var motion_ctrl = new Gtk.EventControllerMotion ();
            motion_ctrl.motion.connect ((x, y) => {
                restore_cursor_and_arm_hide ();
            });
            ((Gtk.Widget) this).add_controller (motion_ctrl);

            map.connect (() => {
                if (application != null && inhibit_cookie == 0) {
                    inhibit_cookie = application.inhibit (
                        this,
                        Gtk.ApplicationInhibitFlags.IDLE | Gtk.ApplicationInhibitFlags.SUSPEND,
                        "Presenting slideshow"
                    );
                }
                restore_cursor_and_arm_hide ();
            });

            close_request.connect (() => {
                cleanup_presentation_state ();
                exit_requested ();
                return false;
            });
        }

        private void cleanup_presentation_state () {
            if (idle_cursor_source != 0) {
                GLib.Source.remove (idle_cursor_source);
                idle_cursor_source = 0;
            }
            if (application != null && inhibit_cookie != 0) {
                application.uninhibit (inhibit_cookie);
                inhibit_cookie = 0;
            }
            set_cursor_from_name (null);
        }

        public override void dispose () {
            cleanup_presentation_state ();
            base.dispose ();
        }

        private void restore_cursor_and_arm_hide () {
            set_cursor_from_name (null);
            if (idle_cursor_source != 0) {
                GLib.Source.remove (idle_cursor_source);
            }
            idle_cursor_source = GLib.Timeout.add_seconds (3, () => {
                idle_cursor_source = 0;
                set_cursor_from_name ("none");
                return GLib.Source.REMOVE;
            });
        }

        private bool on_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
            switch (keyval) {
                case Gdk.Key.Right:
                case Gdk.Key.Down:
                case Gdk.Key.space:
                case Gdk.Key.Return:
                case Gdk.Key.KP_Enter:
                case Gdk.Key.Page_Down:
                    next_requested ();
                    return true;

                case Gdk.Key.Left:
                case Gdk.Key.Up:
                case Gdk.Key.Page_Up:
                    prev_requested ();
                    return true;

                case Gdk.Key.Home:
                    first_requested ();
                    return true;

                case Gdk.Key.End:
                    last_requested ();
                    return true;

                case Gdk.Key.b:
                case Gdk.Key.B:
                case Gdk.Key.period:
                    set_blank_mode (blank_mode == ScreenBlankMode.BLACKOUT ? ScreenBlankMode.NORMAL : ScreenBlankMode.BLACKOUT);
                    return true;

                case Gdk.Key.w:
                case Gdk.Key.W:
                case Gdk.Key.comma:
                    set_blank_mode (blank_mode == ScreenBlankMode.WHITEOUT ? ScreenBlankMode.NORMAL : ScreenBlankMode.WHITEOUT);
                    return true;

                case Gdk.Key.l:
                case Gdk.Key.L:
                    set_laser_visible (!laser_active);
                    laser_toggled (laser_active);
                    return true;

                case Gdk.Key.Escape:
                    exit_requested ();
                    return true;

                default:
                    return false;
            }
        }

        public void set_blank_mode (ScreenBlankMode mode) {
            blank_mode = mode;
            blank_overlay.visible = (mode != ScreenBlankMode.NORMAL);
            blank_overlay.queue_draw ();
            blank_mode_changed (mode);
        }

        public void set_laser_visible (bool visible) {
            laser_active = visible;
            laser_overlay.visible = visible;
            laser_overlay.queue_draw ();
        }

        public void set_laser_position (double nx, double ny, bool visible) {
            laser_nx = nx.clamp (0.0, 1.0);
            laser_ny = ny.clamp (0.0, 1.0);
            laser_active = visible;
            laser_overlay.visible = visible;
            if (visible) {
                laser_overlay.queue_draw ();
            }
        }

        public void set_slide_paintable (Gdk.Paintable paintable, SlideTransition transition = SlideTransition.CROSSFADE) {
            var pic = new Gtk.Picture.for_paintable (paintable);
            pic.content_fit = Gtk.ContentFit.CONTAIN;
            pic.hexpand = true;
            pic.vexpand = true;
            set_slide_widget (pic, transition);
        }

        public void set_slide_widget (Gtk.Widget widget, SlideTransition transition = SlideTransition.CROSSFADE) {
            slide_stack.transition_type = resolve_transition (transition);

            Gtk.Box target_slot = using_slot_a ? slot_b : slot_a;
            while (target_slot.get_first_child () != null) {
                target_slot.remove (target_slot.get_first_child ());
            }
            target_slot.append (widget);

            slide_stack.visible_child_name = using_slot_a ? "b" : "a";
            using_slot_a = !using_slot_a;
        }

        private Gtk.StackTransitionType resolve_transition (SlideTransition transition) {
            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings != null && !gtk_settings.gtk_enable_animations) {
                return Gtk.StackTransitionType.NONE;
            }

            switch (transition) {
                case SlideTransition.CROSSFADE: return Gtk.StackTransitionType.CROSSFADE;
                case SlideTransition.SLIDE_LEFT: return Gtk.StackTransitionType.SLIDE_LEFT;
                case SlideTransition.SLIDE_RIGHT: return Gtk.StackTransitionType.SLIDE_RIGHT;
                case SlideTransition.SLIDE_UP: return Gtk.StackTransitionType.SLIDE_UP;
                case SlideTransition.SLIDE_DOWN: return Gtk.StackTransitionType.SLIDE_DOWN;
                case SlideTransition.NONE:
                default:
                    return Gtk.StackTransitionType.NONE;
            }
        }
    }
}
