/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Widgets {

    public enum ScreenBlankMode {
        NORMAL,
        BLACKOUT,
        WHITEOUT
    }

    private class LaserOverlayWidget : Gtk.Widget {
        public bool active = false;
        public double nx = 0.5;
        public double ny = 0.5;

        construct {
            hexpand = true;
            vexpand = true;
            can_target = false;
            visible = false;
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            if (!active) return;
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;

            float px = (float) (nx.clamp (0.0, 1.0) * (double) w);
            float py = (float) (ny.clamp (0.0, 1.0) * (double) h);

            var outer_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = px - 12.0f, y = py - 12.0f },
                size = Graphene.Size () { width = 24.0f, height = 24.0f }
            };
            var outer_rrect = Gsk.RoundedRect ().init_from_rect (outer_rect, 12.0f);
            snapshot.push_rounded_clip (outer_rrect);
            snapshot.append_color (
                Gdk.RGBA () { red = 0.95f, green = 0.12f, blue = 0.12f, alpha = 0.30f },
                outer_rect
            );
            snapshot.pop ();

            var inner_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = px - 6.0f, y = py - 6.0f },
                size = Graphene.Size () { width = 12.0f, height = 12.0f }
            };
            var inner_rrect = Gsk.RoundedRect ().init_from_rect (inner_rect, 6.0f);
            snapshot.push_rounded_clip (inner_rrect);
            snapshot.append_color (
                Gdk.RGBA () { red = 0.98f, green = 0.15f, blue = 0.15f, alpha = 0.95f },
                inner_rect
            );
            snapshot.pop ();
        }
    }

    private class AnimatedSlideSlot : Adw.Bin {
        public double anim_scale { get; set; default = 1.0; }
        public double anim_opacity { get; set; default = 1.0; }
        public double anim_offset_x { get; set; default = 0.0; }
        public double anim_offset_y { get; set; default = 0.0; }
        public double anim_skew_y { get; set; default = 0.0; }
        public double anim_clip_progress { get; set; default = 1.0; }

        construct {
            hexpand = true;
            vexpand = true;
        }

        public void reset_animation_state () {
            anim_scale = 1.0;
            anim_opacity = 1.0;
            anim_offset_x = 0.0;
            anim_offset_y = 0.0;
            anim_skew_y = 0.0;
            anim_clip_progress = 1.0;
            queue_draw ();
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) {
                base.snapshot (snapshot);
                return;
            }

            bool has_clip = anim_clip_progress < 0.999;
            bool has_opacity = anim_opacity < 0.999;
            bool has_transform = Math.fabs (anim_scale - 1.0) > 0.0005 ||
                                 Math.fabs (anim_offset_x) > 0.0005 ||
                                 Math.fabs (anim_offset_y) > 0.0005 ||
                                 Math.fabs (anim_skew_y) > 0.0005;

            if (has_clip) {
                var clip_rect = Graphene.Rect () {
                    origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                    size = Graphene.Size () {
                        width = (float) (w * anim_clip_progress.clamp (0.0, 1.0)),
                        height = (float) h
                    }
                };
                snapshot.push_clip (clip_rect);
            }

            if (has_opacity) {
                snapshot.push_opacity (anim_opacity.clamp (0.0, 1.0));
            }

            if (has_transform) {
                snapshot.save ();
                float cx = w * 0.5f;
                float cy = h * 0.5f;
                var t = new Gsk.Transform ();
                t = t.translate (Graphene.Point () {
                    x = cx + (float) (anim_offset_x * w),
                    y = cy + (float) (anim_offset_y * h)
                });
                if (Math.fabs (anim_skew_y) > 0.0005) {
                    t = t.skew (0.0f, (float) anim_skew_y);
                }
                t = t.scale ((float) anim_scale, (float) anim_scale);
                t = t.translate (Graphene.Point () { x = -cx, y = -cy });
                snapshot.transform (t);
            }

            base.snapshot (snapshot);

            if (has_transform) {
                snapshot.restore ();
            }
            if (has_opacity) {
                snapshot.pop ();
            }
            if (has_clip) {
                snapshot.pop ();
            }
        }
    }

    public class AudienceWindow : Gtk.Window {
        public signal void next_requested ();
        public signal void prev_requested ();
        public signal void first_requested ();
        public signal void last_requested ();
        public signal void exit_requested ();
        public signal void laser_toggled (bool active);
        public signal void blank_mode_changed (ScreenBlankMode mode);

        private Gtk.Overlay root_overlay;
        private Gtk.Stack slide_stack;
        private AnimatedSlideSlot slot_a;
        private AnimatedSlideSlot slot_b;
        private bool using_slot_a = true;
        private Adw.TimedAnimation? active_animation = null;

        private Gtk.DrawingArea blank_overlay;
        private LaserOverlayWidget laser_overlay;

        private ScreenBlankMode blank_mode = ScreenBlankMode.NORMAL;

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

            slot_a = new AnimatedSlideSlot ();
            slot_b = new AnimatedSlideSlot ();

            slide_stack.add_named (slot_a, "a");
            slide_stack.add_named (slot_b, "b");
            slide_stack.visible_child_name = "a";

            root_overlay.child = slide_stack;

            // Lightweight GSK laser dot overlay
            laser_overlay = new LaserOverlayWidget ();
            root_overlay.add_overlay (laser_overlay);

            // Blackout / Whiteout overlay (above laser_overlay so blanking hides the laser dot)
            blank_overlay = new Gtk.DrawingArea ();
            blank_overlay.hexpand = true;
            blank_overlay.vexpand = true;
            blank_overlay.can_target = true;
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
            var blank_click = new Gtk.GestureClick ();
            blank_click.set_button (Gdk.BUTTON_PRIMARY);
            blank_click.pressed.connect ((n_press, x, y) => {
                blank_click.set_state (Gtk.EventSequenceState.CLAIMED);
            });
            blank_overlay.add_controller (blank_click);
            root_overlay.add_overlay (blank_overlay);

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

            // Left-click to advance slide (blocked when blanked)
            var click_ctrl = new Gtk.GestureClick ();
            click_ctrl.set_button (Gdk.BUTTON_PRIMARY);
            click_ctrl.pressed.connect ((n_press, x, y) => {
                if (blank_mode != ScreenBlankMode.NORMAL) return;
                next_requested ();
            });
            ((Gtk.Widget) this).add_controller (click_ctrl);

            // Scroll wheel to advance / go back
            var scroll_ctrl = new Gtk.EventControllerScroll (
                Gtk.EventControllerScrollFlags.VERTICAL | Gtk.EventControllerScrollFlags.DISCRETE
            );
            scroll_ctrl.scroll.connect ((dx, dy) => {
                if (dy > 0.0) {
                    next_requested ();
                    return true;
                } else if (dy < 0.0) {
                    prev_requested ();
                    return true;
                }
                return false;
            });
            ((Gtk.Widget) this).add_controller (scroll_ctrl);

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
            if (active_animation != null) {
                active_animation.pause ();
                active_animation = null;
            }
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
                case Gdk.Key.BackSpace:
                case Gdk.Key.p:
                case Gdk.Key.P:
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
                    toggle_blank_mode (ScreenBlankMode.BLACKOUT);
                    return true;

                case Gdk.Key.w:
                case Gdk.Key.W:
                case Gdk.Key.comma:
                    toggle_blank_mode (ScreenBlankMode.WHITEOUT);
                    return true;

                case Gdk.Key.l:
                case Gdk.Key.L:
                    set_laser_visible (!laser_overlay.active);
                    laser_toggled (laser_overlay.active);
                    return true;

                case Gdk.Key.Escape:
                    if (blank_mode != ScreenBlankMode.NORMAL) {
                        set_blank_mode (ScreenBlankMode.NORMAL);
                    } else {
                        exit_requested ();
                    }
                    return true;

                default:
                    return false;
            }
        }

        public void set_blank_mode (ScreenBlankMode mode) {
            if (blank_mode == mode) return;
            blank_mode = mode;
            blank_overlay.visible = (mode != ScreenBlankMode.NORMAL);
            blank_overlay.queue_draw ();
            blank_mode_changed (blank_mode);
        }

        public void toggle_blank_mode (ScreenBlankMode mode) {
            set_blank_mode (blank_mode == mode ? ScreenBlankMode.NORMAL : mode);
        }

        public void set_laser_visible (bool visible) {
            laser_overlay.active = visible;
            laser_overlay.visible = visible;
            laser_overlay.queue_draw ();
        }

        public void set_laser_position (double nx, double ny, bool visible) {
            laser_overlay.nx = nx.clamp (0.0, 1.0);
            laser_overlay.ny = ny.clamp (0.0, 1.0);
            laser_overlay.active = visible;
            laser_overlay.visible = visible;
            if (visible) {
                laser_overlay.queue_draw ();
            }
        }

        public void set_slide_paintable (
            Gdk.Paintable paintable,
            SlideTransition transition = SlideTransition.CROSSFADE,
            int duration_ms = 350,
            BuildAnimation build_reveal = BuildAnimation.NONE,
            int build_duration_ms = 250
        ) {
            var pic = new Gtk.Picture.for_paintable (paintable);
            pic.content_fit = Gtk.ContentFit.CONTAIN;
            pic.hexpand = true;
            pic.vexpand = true;
            set_slide_widget (pic, transition, duration_ms, build_reveal, build_duration_ms);
        }

        public void set_slide_widget (
            Gtk.Widget widget,
            SlideTransition transition = SlideTransition.CROSSFADE,
            int duration_ms = 350,
            BuildAnimation build_reveal = BuildAnimation.NONE,
            int build_duration_ms = 250
        ) {
            if (active_animation != null) {
                active_animation.pause ();
                active_animation = null;
            }
            slot_a.reset_animation_state ();
            slot_b.reset_animation_state ();

            bool enable_anim = animations_enabled ();
            int clamped_dur = duration_ms.clamp (50, 5000);
            slide_stack.transition_duration = (uint) clamped_dur;

            bool custom_slide_anim = enable_anim && (
                transition == SlideTransition.ZOOM_IN ||
                transition == SlideTransition.CUBE_ROTATE ||
                transition == SlideTransition.MAGIC_FADE
            );

            slide_stack.transition_type = custom_slide_anim
                ? Gtk.StackTransitionType.NONE
                : resolve_transition (transition, enable_anim);

            AnimatedSlideSlot target_slot = using_slot_a ? slot_b : slot_a;
            target_slot.child = widget;

            slide_stack.visible_child_name = using_slot_a ? "b" : "a";
            using_slot_a = !using_slot_a;

            if (!enable_anim) return;

            if (custom_slide_anim) {
                play_custom_slide_animation (target_slot, transition, clamped_dur);
            } else if (build_reveal != BuildAnimation.NONE && build_reveal != BuildAnimation.APPEAR) {
                play_build_reveal_animation (target_slot, build_reveal, build_duration_ms.clamp (50, 5000));
            }
        }

        private bool animations_enabled () {
            var gtk_settings = Gtk.Settings.get_default ();
            return gtk_settings == null || gtk_settings.gtk_enable_animations;
        }

        private Gtk.StackTransitionType resolve_transition (SlideTransition transition, bool enable_anim) {
            if (!enable_anim) {
                return Gtk.StackTransitionType.NONE;
            }

            switch (transition) {
                case SlideTransition.CROSSFADE: return Gtk.StackTransitionType.CROSSFADE;
                case SlideTransition.SLIDE_LEFT: return Gtk.StackTransitionType.SLIDE_LEFT;
                case SlideTransition.SLIDE_RIGHT: return Gtk.StackTransitionType.SLIDE_RIGHT;
                case SlideTransition.SLIDE_UP: return Gtk.StackTransitionType.SLIDE_UP;
                case SlideTransition.SLIDE_DOWN: return Gtk.StackTransitionType.SLIDE_DOWN;
                case SlideTransition.MOVE_IN_LEFT: return Gtk.StackTransitionType.OVER_LEFT;
                case SlideTransition.REVEAL_LEFT: return Gtk.StackTransitionType.UNDER_LEFT;
                case SlideTransition.NONE:
                default:
                    return Gtk.StackTransitionType.NONE;
            }
        }

        private void play_custom_slide_animation (
            AnimatedSlideSlot slot,
            SlideTransition transition,
            int duration_ms
        ) {
            var target = new Adw.CallbackAnimationTarget ((progress) => {
                switch (transition) {
                    case SlideTransition.ZOOM_IN:
                        slot.anim_scale = 0.85 + 0.15 * progress;
                        slot.anim_opacity = progress;
                        break;
                    case SlideTransition.CUBE_ROTATE:
                        slot.anim_offset_x = 0.35 * (1.0 - progress);
                        slot.anim_scale = 0.88 + 0.12 * progress;
                        slot.anim_skew_y = 0.12 * (1.0 - progress);
                        slot.anim_opacity = 0.25 + 0.75 * progress;
                        break;
                    case SlideTransition.MAGIC_FADE:
                        slot.anim_scale = 0.96 + 0.04 * progress;
                        slot.anim_opacity = progress;
                        break;
                    default:
                        break;
                }
                slot.queue_draw ();
            });

            var anim = new Adw.TimedAnimation (slot, 0.0, 1.0, (uint) duration_ms, target);
            if (transition == SlideTransition.CUBE_ROTATE) {
                anim.easing = Adw.Easing.EASE_IN_OUT_CUBIC;
            } else if (transition == SlideTransition.MAGIC_FADE) {
                anim.easing = Adw.Easing.EASE_IN_OUT_SINE;
            } else {
                anim.easing = Adw.Easing.EASE_OUT_CUBIC;
            }

            anim.done.connect (() => {
                slot.reset_animation_state ();
                if (active_animation == anim) {
                    active_animation = null;
                }
            });

            active_animation = anim;
            anim.play ();
        }

        private void play_build_reveal_animation (
            AnimatedSlideSlot slot,
            BuildAnimation build_reveal,
            int duration_ms
        ) {
            var target = new Adw.CallbackAnimationTarget ((progress) => {
                switch (build_reveal) {
                    case BuildAnimation.DISSOLVE:
                        slot.anim_opacity = progress;
                        break;
                    case BuildAnimation.MOVE_IN:
                        slot.anim_offset_x = 0.18 * (1.0 - progress);
                        slot.anim_opacity = progress;
                        break;
                    case BuildAnimation.POP:
                        slot.anim_scale = 0.82 + 0.18 * progress;
                        slot.anim_opacity = progress.clamp (0.0, 1.0);
                        break;
                    case BuildAnimation.WIPE:
                        slot.anim_clip_progress = progress;
                        break;
                    default:
                        break;
                }
                slot.queue_draw ();
            });

            var anim = new Adw.TimedAnimation (slot, 0.0, 1.0, (uint) duration_ms, target);
            anim.easing = (build_reveal == BuildAnimation.POP)
                ? Adw.Easing.EASE_OUT_BACK
                : Adw.Easing.EASE_OUT_CUBIC;

            anim.done.connect (() => {
                slot.reset_animation_state ();
                if (active_animation == anim) {
                    active_animation = null;
                }
            });

            active_animation = anim;
            anim.play ();
        }
    }
}
