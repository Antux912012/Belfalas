/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;
using Belfalas.Engines.Canvas;

namespace Belfalas.Widgets {

    public enum ScreenBlankMode {
        NORMAL,
        BLACKOUT,
        WHITEOUT
    }

    private class BlankOverlayWidget : Gtk.Widget {
        public ScreenBlankMode mode { get; set; default = ScreenBlankMode.NORMAL; }

        construct {
            hexpand = true;
            vexpand = true;
            can_target = true;
            visible = false;
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;

            var rect = Graphene.Rect () {
                origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                size = Graphene.Size () { width = (float) w, height = (float) h }
            };
            var rgba = (mode == ScreenBlankMode.BLACKOUT)
                ? Gdk.RGBA () { red = 0.0f, green = 0.0f, blue = 0.0f, alpha = 1.0f }
                : Gdk.RGBA () { red = 1.0f, green = 1.0f, blue = 1.0f, alpha = 1.0f };
            snapshot.append_color (rgba, rect);
        }
    }

    private class LaserOverlayWidget : Gtk.Widget {
        private const int TRAIL_CAPACITY = 28;
        private const int64 TRAIL_LIFETIME_US = 450000;

        private struct TrailPoint {
            public double nx;
            public double ny;
            public int64 time_us;
        }

        public bool active = false;
        public double nx = 0.5;
        public double ny = 0.5;
        public double slide_aspect { get; set; default = 16.0 / 9.0; }

        private TrailPoint[] ring = new TrailPoint[TRAIL_CAPACITY];
        private int ring_head = 0;
        private int ring_count = 0;
        private uint tick_id = 0;

        construct {
            hexpand = true;
            vexpand = true;
            can_target = false;
            visible = false;
        }

        public void record_position (double new_nx, double new_ny, bool is_active) {
            nx = new_nx.clamp (0.0, 1.0);
            ny = new_ny.clamp (0.0, 1.0);
            active = is_active;
            if (is_active) {
                int64 now_us = GLib.get_monotonic_time ();
                ring[ring_head] = TrailPoint () { nx = nx, ny = ny, time_us = now_us };
                ring_head = (ring_head + 1) % TRAIL_CAPACITY;
                if (ring_count < TRAIL_CAPACITY) {
                    ring_count++;
                }
                visible = true;
                ensure_tick ();
            } else if (ring_count == 0) {
                visible = false;
            }
            queue_draw ();
        }

        private void ensure_tick () {
            if (tick_id != 0) return;
            tick_id = add_tick_callback ((w, clock) => {
                int64 now_us = GLib.get_monotonic_time ();
                bool any_alive = false;
                for (int i = 0; i < ring_count; i++) {
                    int idx = (ring_head - 1 - i + TRAIL_CAPACITY) % TRAIL_CAPACITY;
                    if (now_us - ring[idx].time_us < TRAIL_LIFETIME_US) {
                        any_alive = true;
                        break;
                    }
                }
                if (!any_alive && !active) {
                    ring_count = 0;
                    visible = false;
                    tick_id = 0;
                    queue_draw ();
                    return GLib.Source.REMOVE;
                }
                queue_draw ();
                return GLib.Source.CONTINUE;
            });
        }

        private void compute_fit_rect (int w, int h, out float fx, out float fy, out float fw, out float fh) {
            double asp = (slide_aspect > 0.01) ? slide_aspect : (16.0 / 9.0);
            double scale = Math.fmin ((double) w / asp, (double) h);
            fw = (float) (asp * scale);
            fh = (float) scale;
            fx = ((float) w - fw) * 0.5f;
            fy = ((float) h - fh) * 0.5f;
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;
            if (!active && ring_count == 0) return;

            float fx, fy, fw, fh;
            compute_fit_rect (w, h, out fx, out fy, out fw, out fh);

            int64 now_us = GLib.get_monotonic_time ();
            if (ring_count >= 2) {
                int oldest_idx = (ring_head - ring_count + TRAIL_CAPACITY) % TRAIL_CAPACITY;
                for (int i = 1; i < ring_count; i++) {
                    int idx0 = (oldest_idx + i - 1) % TRAIL_CAPACITY;
                    int idx1 = (oldest_idx + i) % TRAIL_CAPACITY;
                    int64 age1 = now_us - ring[idx1].time_us;
                    if (age1 >= TRAIL_LIFETIME_US) continue;

                    double life = 1.0 - ((double) age1 / (double) TRAIL_LIFETIME_US);
                    float x0 = fx + (float) (ring[idx0].nx * fw);
                    float y0 = fy + (float) (ring[idx0].ny * fh);
                    float x1 = fx + (float) (ring[idx1].nx * fw);
                    float y1 = fy + (float) (ring[idx1].ny * fh);

                    var pb = new Gsk.PathBuilder ();
                    pb.move_to (x0, y0);
                    pb.line_to (x1, y1);
                    var stroke = new Gsk.Stroke ((float) (2.0 + 5.5 * life));
                    stroke.set_line_cap (Gsk.LineCap.ROUND);
                    var trail_rgba = Gdk.RGBA () {
                        red = 0.98f,
                        green = 0.16f,
                        blue = 0.16f,
                        alpha = (float) (0.55 * life * life)
                    };
                    snapshot.append_stroke (pb.to_path (), stroke, trail_rgba);
                }
            }

            if (!active) return;

            float px = fx + (float) (nx.clamp (0.0, 1.0) * fw);
            float py = fy + (float) (ny.clamp (0.0, 1.0) * fh);

            var outer_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = px - 13.0f, y = py - 13.0f },
                size = Graphene.Size () { width = 26.0f, height = 26.0f }
            };
            var outer_rrect = Gsk.RoundedRect ().init_from_rect (outer_rect, 13.0f);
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

        public override void dispose () {
            if (tick_id != 0) {
                remove_tick_callback (tick_id);
                tick_id = 0;
            }
            base.dispose ();
        }
    }

    private class InkOverlayWidget : Gtk.Widget {
        public double slide_aspect { get; set; default = 16.0 / 9.0; }
        private Gee.ArrayList<InkStroke> strokes = new Gee.ArrayList<InkStroke> ();
        private InkStroke? live_stroke = null;

        construct {
            hexpand = true;
            vexpand = true;
            can_target = false;
        }

        public void set_strokes (Gee.ArrayList<InkStroke> list, InkStroke? live = null) {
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
            if (strokes.size == 0 && live_stroke == null) return;
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;

            double asp = (slide_aspect > 0.01) ? slide_aspect : (16.0 / 9.0);
            double scale = Math.fmin ((double) w / asp, (double) h);
            float fw = (float) (asp * scale);
            float fh = (float) scale;
            float fx = ((float) w - fw) * 0.5f;
            float fy = ((float) h - fh) * 0.5f;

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
    }

    private class TransitionStage : Gtk.Widget {
        private Adw.Bin outgoing_slot;
        private Adw.Bin incoming_slot;

        private SlideTransition active_transition = SlideTransition.NONE;
        private BuildAnimation active_build = BuildAnimation.NONE;
        private int active_duration_ms = 350;
        private double progress = 1.0;
        private int64 start_time_us = 0;
        private uint tick_id = 0;
        private bool animating = false;

        private Presentation? magic_pres = null;
        private SlideModel? magic_from = null;
        private SlideModel? magic_to = null;
        private int magic_from_max_step = int.MAX;
        private int magic_to_max_step = int.MAX;
        private Gee.HashMap<string, Gdk.Texture> magic_tex_cache = new Gee.HashMap<string, Gdk.Texture> ();

        construct {
            hexpand = true;
            vexpand = true;
            overflow = Gtk.Overflow.HIDDEN;

            outgoing_slot = new Adw.Bin ();
            outgoing_slot.hexpand = true;
            outgoing_slot.vexpand = true;
            outgoing_slot.visible = false;
            outgoing_slot.set_parent (this);

            incoming_slot = new Adw.Bin ();
            incoming_slot.hexpand = true;
            incoming_slot.vexpand = true;
            incoming_slot.set_parent (this);
        }

        public void set_magic_move_context (
            Presentation? pres,
            SlideModel? from_slide,
            SlideModel? to_slide,
            int from_max_step = int.MAX,
            int to_max_step = int.MAX
        ) {
            magic_pres = pres;
            magic_from = from_slide;
            magic_to = to_slide;
            magic_from_max_step = from_max_step;
            magic_to_max_step = to_max_step;
        }

        public void set_content (
            Gtk.Widget widget,
            SlideTransition transition,
            int duration_ms,
            BuildAnimation build_reveal,
            int build_duration_ms
        ) {
            stop_tick ();

            var prev = incoming_slot.child;
            incoming_slot.child = null;
            outgoing_slot.child = prev;
            incoming_slot.child = widget;

            bool gtk_anim = animations_enabled ();
            int physics = Belfalas.Services.Settings.get_default ().animation_physics;
            bool is_instant = !gtk_anim || (physics == AnimationPhysics.INSTANT);

            bool has_build = (build_reveal != BuildAnimation.NONE && build_reveal != BuildAnimation.APPEAR);
            bool has_slide = (transition != SlideTransition.NONE && prev != null);

            if (is_instant || (!has_build && !has_slide)) {
                finish_animation ();
                return;
            }

            active_transition = has_build ? SlideTransition.NONE : transition;
            active_build = has_build ? build_reveal : BuildAnimation.NONE;
            int raw_dur = has_build ? build_duration_ms : duration_ms;
            if (physics == AnimationPhysics.SMOOTH) {
                raw_dur = (int) Math.round ((double) raw_dur * 1.25);
            }
            active_duration_ms = raw_dur.clamp (50, 5000);
            progress = 0.0;
            start_time_us = 0;
            animating = true;
            outgoing_slot.visible = (outgoing_slot.child != null);

            tick_id = add_tick_callback ((w, clock) => {
                int64 now_us = clock.get_frame_time ();
                if (start_time_us == 0) {
                    start_time_us = now_us;
                }
                double elapsed_ms = (double) (now_us - start_time_us) / 1000.0;
                progress = (elapsed_ms / (double) active_duration_ms).clamp (0.0, 1.0);
                queue_draw ();

                if (progress >= 1.0) {
                    tick_id = 0;
                    finish_animation ();
                    return GLib.Source.REMOVE;
                }
                return GLib.Source.CONTINUE;
            });
            queue_draw ();
        }

        public void cancel_animation () {
            stop_tick ();
            finish_animation ();
        }

        private void stop_tick () {
            if (tick_id != 0) {
                remove_tick_callback (tick_id);
                tick_id = 0;
            }
        }

        private void finish_animation () {
            animating = false;
            progress = 1.0;
            active_transition = SlideTransition.NONE;
            active_build = BuildAnimation.NONE;
            outgoing_slot.child = null;
            outgoing_slot.visible = false;
            queue_draw ();
        }

        private static bool animations_enabled () {
            var gtk_settings = Gtk.Settings.get_default ();
            return gtk_settings == null || gtk_settings.gtk_enable_animations;
        }

        private static double ease_out_cubic (double t) {
            double u = 1.0 - t;
            return 1.0 - u * u * u;
        }

        private static double ease_in_out_cubic (double t) {
            return (t < 0.5) ? (4.0 * t * t * t) : (1.0 - Math.pow (-2.0 * t + 2.0, 3.0) / 2.0);
        }

        private static double ease_in_out_sine (double t) {
            return -(Math.cos (Math.PI * t) - 1.0) / 2.0;
        }

        private static double ease_out_back (double t) {
            const double c1 = 1.70158;
            const double c3 = c1 + 1.0;
            double u = t - 1.0;
            return 1.0 + c3 * u * u * u + c1 * u * u;
        }

        protected override void size_allocate (int width, int height, int baseline) {
            int min_w, nat_w, min_h, nat_h;
            if (outgoing_slot.visible) {
                outgoing_slot.measure (Gtk.Orientation.HORIZONTAL, -1, out min_w, out nat_w, null, null);
                outgoing_slot.measure (Gtk.Orientation.VERTICAL, width, out min_h, out nat_h, null, null);
                outgoing_slot.allocate (width, height, baseline, null);
            }
            if (incoming_slot.visible) {
                incoming_slot.measure (Gtk.Orientation.HORIZONTAL, -1, out min_w, out nat_w, null, null);
                incoming_slot.measure (Gtk.Orientation.VERTICAL, width, out min_h, out nat_h, null, null);
                incoming_slot.allocate (width, height, baseline, null);
            }
        }

        private void draw_transformed_slot (
            Gtk.Snapshot snapshot,
            Adw.Bin slot,
            int w,
            int h,
            double offset_x_px,
            double offset_y_px,
            double scale_xy,
            double opacity
        ) {
            if (opacity <= 0.001) return;
            bool need_opacity = opacity < 0.999;
            bool need_tx = Math.fabs (offset_x_px) > 0.05 || Math.fabs (offset_y_px) > 0.05 || Math.fabs (scale_xy - 1.0) > 0.0005;

            if (need_opacity) {
                snapshot.push_opacity (opacity.clamp (0.0, 1.0));
            }
            if (need_tx) {
                float cx = (float) w * 0.5f;
                float cy = (float) h * 0.5f;
                var tr = new Gsk.Transform ();
                tr = tr.translate (Graphene.Point () { x = cx + (float) offset_x_px, y = cy + (float) offset_y_px });
                if (Math.fabs (scale_xy - 1.0) > 0.0005) {
                    tr = tr.scale ((float) scale_xy, (float) scale_xy);
                }
                tr = tr.translate (Graphene.Point () { x = -cx, y = -cy });
                snapshot.save ();
                snapshot.transform (tr);
            }

            snapshot_child (slot, snapshot);

            if (need_tx) {
                snapshot.restore ();
            }
            if (need_opacity) {
                snapshot.pop ();
            }
        }

        private void draw_cube_face (
            Gtk.Snapshot snapshot,
            Adw.Bin slot,
            int w,
            int h,
            float angle_deg,
            double opacity
        ) {
            float cx = (float) w * 0.5f;
            float cy = (float) h * 0.5f;
            float half_w = cx;
            float depth = (float) Math.fmax (w, h) * 1.6f;

            var tr = new Gsk.Transform ();
            tr = tr.translate (Graphene.Point () { x = cx, y = cy });
            tr = tr.perspective (depth);
            tr = tr.translate_3d (Graphene.Point3D () { x = 0.0f, y = 0.0f, z = -half_w });
            tr = tr.rotate_3d (angle_deg, Graphene.Vec3.y_axis ());
            tr = tr.translate_3d (Graphene.Point3D () { x = 0.0f, y = 0.0f, z = half_w });
            tr = tr.translate (Graphene.Point () { x = -cx, y = -cy });

            if (opacity < 0.999) {
                snapshot.push_opacity (opacity.clamp (0.0, 1.0));
            }
            snapshot.save ();
            snapshot.transform (tr);
            snapshot_child (slot, snapshot);
            snapshot.restore ();
            if (opacity < 0.999) {
                snapshot.pop ();
            }
        }

        private static bool items_match_magic (CanvasItemModel a, CanvasItemModel b) {
            if (a.id == b.id) return true;
            if (a.item_type != b.item_type) return false;
            if (a.asset_id.strip () != "" && a.asset_id == b.asset_id) return true;
            if (a.text.strip () != "" && a.text == b.text) return true;
            return false;
        }

        private void snapshot_magic_move (Gtk.Snapshot snapshot, int w, int h, double t) {
            double p = ease_in_out_cubic (t);
            double vw = magic_pres.aspect_ratio.virtual_width ();
            double vh = magic_pres.aspect_ratio.virtual_height ();
            double min_x = magic_pres.aspect_ratio.min_x ();

            double scale = Math.fmin ((double) w / vw, (double) h / vh);
            double slide_w = vw * scale;
            double slide_h = vh * scale;
            double off_x = ((double) w - slide_w) * 0.5;
            double off_y = ((double) h - slide_h) * 0.5;

            var slide_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = (float) off_x, y = (float) off_y },
                size = Graphene.Size () { width = (float) slide_w, height = (float) slide_h }
            };

            snapshot.push_clip (slide_rect);
            GskSlidePainter.draw_slide_background (snapshot, magic_pres, magic_from, off_x, off_y, slide_w, slide_h);
            snapshot.push_opacity (p);
            GskSlidePainter.draw_slide_background (snapshot, magic_pres, magic_to, off_x, off_y, slide_w, slide_h);
            snapshot.pop ();

            var pango_ctx = get_pango_context ();
            var from_items = new Gee.ArrayList<CanvasItemModel> ();
            foreach (var it in magic_from.items) {
                if (it.build_step <= magic_from_max_step) from_items.add (it);
            }
            var to_items = new Gee.ArrayList<CanvasItemModel> ();
            foreach (var it in magic_to.items) {
                if (it.build_step <= magic_to_max_step) to_items.add (it);
            }

            var matched_from = new Gee.HashSet<CanvasItemModel> ();
            var matched_to = new Gee.HashSet<CanvasItemModel> ();
            var pairs_a = new Gee.ArrayList<CanvasItemModel> ();
            var pairs_b = new Gee.ArrayList<CanvasItemModel> ();

            foreach (var b in to_items) {
                CanvasItemModel? match_a = null;
                foreach (var a in from_items) {
                    if (matched_from.contains (a)) continue;
                    if (a.id == b.id) {
                        match_a = a;
                        break;
                    }
                }
                if (match_a == null) {
                    foreach (var a in from_items) {
                        if (matched_from.contains (a)) continue;
                        if (items_match_magic (a, b)) {
                            match_a = a;
                            break;
                        }
                    }
                }
                if (match_a != null) {
                    matched_from.add (match_a);
                    matched_to.add (b);
                    pairs_a.add (match_a);
                    pairs_b.add (b);
                }
            }

            // Unmatched outgoing items fade out
            if (p < 0.999) {
                snapshot.push_opacity (1.0 - p);
                foreach (var a in from_items) {
                    if (matched_from.contains (a)) continue;
                    double px = off_x + (a.x - min_x) * scale;
                    double py = off_y + a.y * scale;
                    GskSlidePainter.draw_item_node (
                        snapshot, pango_ctx, a, magic_pres.assets,
                        px, py, a.width * scale, a.height * scale, scale, magic_tex_cache
                    );
                }
                snapshot.pop ();
            }

            // Matched items interpolate smoothly across slides
            for (int i = 0; i < pairs_a.size; i++) {
                var a = pairs_a[i];
                var b = pairs_b[i];
                double ix = a.x + (b.x - a.x) * p;
                double iy = a.y + (b.y - a.y) * p;
                double iw = a.width + (b.width - a.width) * p;
                double ih = a.height + (b.height - a.height) * p;
                double irot = a.rotation_deg + (b.rotation_deg - a.rotation_deg) * p;

                double px = off_x + (ix - min_x) * scale;
                double py = off_y + iy * scale;
                double pw = iw * scale;
                double ph = ih * scale;

                var interp = b.clone_item (false);
                interp.x = ix;
                interp.y = iy;
                interp.width = iw;
                interp.height = ih;
                interp.rotation_deg = irot;

                GskSlidePainter.draw_item_node (
                    snapshot, pango_ctx, interp, magic_pres.assets,
                    px, py, pw, ph, scale, magic_tex_cache
                );
            }

            // Unmatched incoming items fade in
            if (p > 0.001) {
                snapshot.push_opacity (p);
                foreach (var b in to_items) {
                    if (matched_to.contains (b)) continue;
                    double px = off_x + (b.x - min_x) * scale;
                    double py = off_y + b.y * scale;
                    GskSlidePainter.draw_item_node (
                        snapshot, pango_ctx, b, magic_pres.assets,
                        px, py, b.width * scale, b.height * scale, scale, magic_tex_cache
                    );
                }
                snapshot.pop ();
            }

            snapshot.pop ();
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;

            if (!animating || progress >= 1.0) {
                snapshot_child (incoming_slot, snapshot);
                return;
            }

            var bounds = Graphene.Rect () {
                origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                size = Graphene.Size () { width = (float) w, height = (float) h }
            };
            snapshot.push_clip (bounds);

            if (active_build != BuildAnimation.NONE) {
                if (outgoing_slot.child != null) {
                    snapshot_child (outgoing_slot, snapshot);
                }
                double p = (active_build == BuildAnimation.POP)
                    ? ease_out_back (progress)
                    : ease_out_cubic (progress);

                switch (active_build) {
                    case BuildAnimation.DISSOLVE:
                        draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, 0.0, 1.0, p);
                        break;
                    case BuildAnimation.MOVE_IN:
                        draw_transformed_slot (snapshot, incoming_slot, w, h, 0.18 * w * (1.0 - p), 0.0, 1.0, p);
                        break;
                    case BuildAnimation.POP:
                        draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, 0.0, 0.82 + 0.18 * p, progress.clamp (0.0, 1.0));
                        break;
                    case BuildAnimation.WIPE: {
                        var clip_r = Graphene.Rect () {
                            origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                            size = Graphene.Size () { width = (float) (w * p.clamp (0.0, 1.0)), height = (float) h }
                        };
                        snapshot.push_clip (clip_r);
                        snapshot_child (incoming_slot, snapshot);
                        snapshot.pop ();
                        break;
                    }
                    default:
                        snapshot_child (incoming_slot, snapshot);
                        break;
                }
                snapshot.pop ();
                return;
            }

            switch (active_transition) {
                case SlideTransition.CROSSFADE: {
                    double p = ease_in_out_sine (progress);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, 0.0, 0.0, 1.0, 1.0 - p);
                    }
                    draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, 0.0, 1.0, p);
                    break;
                }
                case SlideTransition.SLIDE_LEFT: {
                    double p = ease_in_out_cubic (progress);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, -w * p, 0.0, 1.0, 1.0);
                    }
                    draw_transformed_slot (snapshot, incoming_slot, w, h, w * (1.0 - p), 0.0, 1.0, 1.0);
                    break;
                }
                case SlideTransition.SLIDE_RIGHT: {
                    double p = ease_in_out_cubic (progress);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, w * p, 0.0, 1.0, 1.0);
                    }
                    draw_transformed_slot (snapshot, incoming_slot, w, h, -w * (1.0 - p), 0.0, 1.0, 1.0);
                    break;
                }
                case SlideTransition.SLIDE_UP: {
                    double p = ease_in_out_cubic (progress);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, 0.0, -h * p, 1.0, 1.0);
                    }
                    draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, h * (1.0 - p), 1.0, 1.0);
                    break;
                }
                case SlideTransition.SLIDE_DOWN: {
                    double p = ease_in_out_cubic (progress);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, 0.0, h * p, 1.0, 1.0);
                    }
                    draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, -h * (1.0 - p), 1.0, 1.0);
                    break;
                }
                case SlideTransition.MOVE_IN_LEFT: {
                    double p = ease_out_cubic (progress);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, 0.0, 0.0, 1.0 - 0.04 * p, 1.0 - 0.35 * p);
                    }
                    draw_transformed_slot (snapshot, incoming_slot, w, h, w * (1.0 - p), 0.0, 1.0, 1.0);
                    break;
                }
                case SlideTransition.REVEAL_LEFT: {
                    double p = ease_out_cubic (progress);
                    draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, 0.0, 1.0, 1.0);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, -w * p, 0.0, 1.0, 1.0);
                    }
                    break;
                }
                case SlideTransition.ZOOM_IN: {
                    double p = ease_out_cubic (progress);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, 0.0, 0.0, 1.0 + 0.12 * p, 1.0 - p);
                    }
                    draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, 0.0, 0.85 + 0.15 * p, p);
                    break;
                }
                case SlideTransition.CUBE_ROTATE: {
                    double p = ease_in_out_cubic (progress);
                    float out_angle = (float) (-90.0 * p);
                    float in_angle = (float) (90.0 * (1.0 - p));
                    if (p < 0.5) {
                        draw_cube_face (snapshot, incoming_slot, w, h, in_angle, 0.65 + 0.35 * p);
                        if (outgoing_slot.child != null) {
                            draw_cube_face (snapshot, outgoing_slot, w, h, out_angle, 1.0 - 0.35 * p);
                        }
                    } else {
                        if (outgoing_slot.child != null) {
                            draw_cube_face (snapshot, outgoing_slot, w, h, out_angle, 1.0 - 0.35 * p);
                        }
                        draw_cube_face (snapshot, incoming_slot, w, h, in_angle, 0.65 + 0.35 * p);
                    }
                    break;
                }
                case SlideTransition.MAGIC_MOVE: {
                    if (magic_pres != null && magic_from != null && magic_to != null) {
                        snapshot_magic_move (snapshot, w, h, progress);
                    } else {
                        double p = ease_in_out_sine (progress);
                        if (outgoing_slot.child != null) {
                            draw_transformed_slot (snapshot, outgoing_slot, w, h, 0.0, 0.0, 1.0, 1.0 - p);
                        }
                        draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, 0.0, 0.96 + 0.04 * p, p);
                    }
                    break;
                }
                case SlideTransition.MAGIC_FADE: {
                    double p = ease_in_out_sine (progress);
                    if (outgoing_slot.child != null) {
                        draw_transformed_slot (snapshot, outgoing_slot, w, h, 0.0, 0.0, 1.0, 1.0 - p);
                    }
                    draw_transformed_slot (snapshot, incoming_slot, w, h, 0.0, 0.0, 0.96 + 0.04 * p, p);
                    break;
                }
                case SlideTransition.NONE:
                default:
                    snapshot_child (incoming_slot, snapshot);
                    break;
            }

            snapshot.pop ();
        }

        public override void dispose () {
            stop_tick ();
            magic_tex_cache.clear ();
            if (outgoing_slot != null) {
                outgoing_slot.unparent ();
            }
            if (incoming_slot != null) {
                incoming_slot.unparent ();
            }
            base.dispose ();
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
        private TransitionStage stage;

        private BlankOverlayWidget blank_overlay;
        private InkOverlayWidget ink_overlay;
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

            stage = new TransitionStage ();
            root_overlay.child = stage;

            // Live ink overlay above slide stage, below laser & blanking
            ink_overlay = new InkOverlayWidget ();
            root_overlay.add_overlay (ink_overlay);

            // Lightweight GSK laser dot + fading trail overlay
            laser_overlay = new LaserOverlayWidget ();
            root_overlay.add_overlay (laser_overlay);

            // Blackout / Whiteout overlay (above laser_overlay so blanking hides the laser dot)
            blank_overlay = new BlankOverlayWidget ();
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
            if (stage != null) {
                stage.cancel_animation ();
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

        public void set_slide_aspect (double aspect) {
            double safe = (aspect > 0.01) ? aspect : (16.0 / 9.0);
            laser_overlay.slide_aspect = safe;
            ink_overlay.slide_aspect = safe;
        }

        public void set_ink_strokes (Gee.ArrayList<InkStroke> strokes, InkStroke? live_stroke = null) {
            ink_overlay.set_strokes (strokes, live_stroke);
        }

        public void set_magic_move_context (
            Presentation? pres,
            SlideModel? from_slide,
            SlideModel? to_slide,
            int from_max_step = int.MAX,
            int to_max_step = int.MAX
        ) {
            stage.set_magic_move_context (pres, from_slide, to_slide, from_max_step, to_max_step);
        }

        public void set_blank_mode (ScreenBlankMode mode) {
            if (blank_mode == mode) return;
            blank_mode = mode;
            blank_overlay.mode = mode;
            blank_overlay.visible = (mode != ScreenBlankMode.NORMAL);
            blank_overlay.queue_draw ();
            blank_mode_changed (blank_mode);
        }

        public void toggle_blank_mode (ScreenBlankMode mode) {
            set_blank_mode (blank_mode == mode ? ScreenBlankMode.NORMAL : mode);
        }

        public void set_laser_visible (bool visible) {
            laser_overlay.record_position (laser_overlay.nx, laser_overlay.ny, visible);
        }

        public void set_laser_position (double nx, double ny, bool visible) {
            laser_overlay.record_position (nx, ny, visible);
        }

        public void set_slide_paintable (
            Gdk.Paintable paintable,
            SlideTransition transition = SlideTransition.CROSSFADE,
            int duration_ms = 350,
            BuildAnimation build_reveal = BuildAnimation.NONE,
            int build_duration_ms = 250
        ) {
            int iw = paintable.get_intrinsic_width ();
            int ih = paintable.get_intrinsic_height ();
            if (iw > 0 && ih > 0) {
                set_slide_aspect ((double) iw / (double) ih);
            }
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
            stage.set_content (widget, transition, duration_ms, build_reveal, build_duration_ms);
        }
    }
}
