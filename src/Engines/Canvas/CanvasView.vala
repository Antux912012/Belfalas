/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Canvas {

    public class CanvasView : Gtk.Widget {
        private const double MIN_ITEM_SIZE = 40.0;
        private const double SNAP_THRESHOLD = 8.0;

        private CanvasLayout canvas_layout;
        private AssetStore? current_assets = null;
        private Gee.ArrayList<CanvasItemWidget> item_widgets = new Gee.ArrayList<CanvasItemWidget> ();

        private bool has_snap_x = false;
        private double snap_x_virtual = 0.0;
        private bool has_snap_y = false;
        private double snap_y_virtual = 0.0;

        private double drag_orig_x = 0.0;
        private double drag_orig_y = 0.0;
        private double drag_orig_w = 0.0;
        private double drag_orig_h = 0.0;
        private double[]? cached_x_snap_targets = null;
        private double[]? cached_y_snap_targets = null;

        private SlideModel? _slide = null;
        public Presentation? presentation { get; set; default = null; }
        public SlideModel? slide { get { return _slide; } }
        public HistoryManager? history { get; set; default = null; }
        public CanvasItemModel? selected_item { get; private set; default = null; }

        private bool _dark_stage = true;
        public bool dark_stage {
            get { return _dark_stage; }
            set {
                _dark_stage = value;
                queue_draw ();
            }
        }

        public signal void selection_changed (CanvasItemModel? item);
        public signal void slide_modified ();

        construct {
            hexpand = true;
            vexpand = true;
            focusable = true;

            canvas_layout = new CanvasLayout ();
            set_layout_manager (canvas_layout);

            // Click on empty background deselects
            var bg_click = new Gtk.GestureClick ();
            bg_click.set_button (Gdk.BUTTON_PRIMARY);
            bg_click.set_propagation_phase (Gtk.PropagationPhase.BUBBLE);
            bg_click.pressed.connect ((n_press, x, y) => {
                var picked = pick (x, y, Gtk.PickFlags.DEFAULT);
                if (picked == this) {
                    select_item (null);
                    grab_focus ();
                }
            });
            add_controller (bg_click);

            // DropTarget for image files
            var drop_target = new Gtk.DropTarget (typeof (GLib.File), Gdk.DragAction.COPY);
            drop_target.drop.connect ((val, x, y) => {
                if (slide == null || current_assets == null) return false;
                if (!val.holds (typeof (GLib.File))) return false;
                var file = (GLib.File) val.get_object ();
                return handle_image_drop (file, x, y);
            });
            add_controller (drop_target);

            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
                if (keyval == Gdk.Key.Escape) {
                    if (selected_item != null) {
                        select_item (null);
                        return true;
                    }
                    return false;
                }
                if (selected_item != null && slide != null) {
                    double step = ((state & Gdk.ModifierType.SHIFT_MASK) != 0) ? 10.0 : 1.0;
                    double dx = 0.0;
                    double dy = 0.0;
                    switch (keyval) {
                        case Gdk.Key.Left:
                            dx = -step;
                            break;
                        case Gdk.Key.Right:
                            dx = step;
                            break;
                        case Gdk.Key.Up:
                            dy = -step;
                            break;
                        case Gdk.Key.Down:
                            dy = step;
                            break;
                        default:
                            return false;
                    }
                    double ox = selected_item.x;
                    double oy = selected_item.y;
                    double ow = selected_item.width;
                    double oh = selected_item.height;
                    if (history != null) {
                        history.push_and_execute (
                            new MoveResizeCommand (selected_item, ox, oy, ow, oh, ox + dx, oy + dy, ow, oh)
                        );
                    } else {
                        selected_item.x = ox + dx;
                        selected_item.y = oy + dy;
                    }
                    queue_allocate ();
                    queue_draw ();
                    slide_modified ();
                    return true;
                }
                return false;
            });
            add_controller (key_ctrl);
        }

        public void set_presentation_slide (Presentation pres, int slide_index) {
            this.presentation = pres;
            SlideModel? s = (slide_index >= 0 && slide_index < pres.slides.size) ? pres.slides[slide_index] : null;
            set_slide (s, pres.aspect_ratio, pres.assets);
        }

        public void set_slide (
            SlideModel? slide,
            AspectRatio aspect_ratio = AspectRatio.RATIO_16_9,
            AssetStore? assets = null
        ) {
            this._slide = slide;
            this.current_assets = assets ?? (presentation != null ? presentation.assets : null);
            canvas_layout.aspect_ratio = aspect_ratio;
            select_item (null);
            rebuild_item_widgets ();
        }

        public void refresh () {
            if (slide == null) {
                clear_item_widgets ();
                queue_draw ();
                return;
            }
            if (presentation != null) {
                canvas_layout.aspect_ratio = presentation.aspect_ratio;
                current_assets = presentation.assets;
            }
            rebuild_item_widgets ();
        }

        public void select_item (CanvasItemModel? item) {
            if (selected_item == item) return;
            if (item != null) {
                grab_focus ();
            }
            selected_item = item;
            foreach (var w in item_widgets) {
                w.selected = (item != null && w.item == item);
            }
            selection_changed (selected_item);
            queue_draw ();
        }

        public void delete_selected_item () {
            if (slide == null || selected_item == null) return;
            var target = selected_item;
            select_item (null);
            if (history != null) {
                history.push_and_execute (new RemoveItemCommand (slide, target));
            } else {
                slide.items.remove (target);
            }
            rebuild_item_widgets ();
            slide_modified ();
        }

        private void clear_item_widgets () {
            foreach (var w in item_widgets) {
                w.unparent ();
            }
            item_widgets.clear ();
        }

        private void rebuild_item_widgets () {
            clear_item_widgets ();
            if (slide == null) {
                queue_draw ();
                return;
            }

            canvas_layout.compute_metrics (get_width (), get_height ());

            foreach (var item in slide.items) {
                CanvasItemWidget widget;
                switch (item.item_type) {
                    case CanvasItemType.SHAPE:
                        widget = new ShapeItemWidget (item);
                        break;
                    case CanvasItemType.IMAGE:
                        widget = new ImageItemWidget (item);
                        break;
                    case CanvasItemType.TEXT:
                    default:
                        var text_w = new TextItemWidget (item);
                        text_w.text_committed.connect ((model, old_txt, new_txt) => {
                            if (history != null) {
                                // Text was already updated in model; push command with old_txt -> new_txt
                                model.text = old_txt;
                                history.push_and_execute (new ItemTextCommand (model, old_txt, new_txt));
                            }
                            slide_modified ();
                        });
                        widget = text_w;
                        break;
                }

                widget.assets = current_assets;
                widget.scale = canvas_layout.scale;
                widget.selected = (selected_item != null && selected_item == item);

                widget.item_selected.connect ((w) => {
                    select_item (w.item);
                });

                widget.move_started.connect ((w) => {
                    drag_orig_x = w.item.x;
                    drag_orig_y = w.item.y;
                    drag_orig_w = w.item.width;
                    drag_orig_h = w.item.height;
                    cached_x_snap_targets = collect_x_snap_targets (w.item);
                    cached_y_snap_targets = collect_y_snap_targets (w.item);
                });

                widget.move_updated.connect ((w, dx_px, dy_px) => {
                    double s = (canvas_layout.scale > 0.0001) ? canvas_layout.scale : 0.0001;
                    double raw_x = drag_orig_x + dx_px / s;
                    double raw_y = drag_orig_y + dy_px / s;
                    apply_move_with_snap (w.item, raw_x, raw_y);
                    queue_allocate ();
                    queue_draw ();
                });

                widget.move_finished.connect ((w, old_x, old_y, old_w, old_h) => {
                    cached_x_snap_targets = null;
                    cached_y_snap_targets = null;
                    clear_snap_lines ();
                    double new_x = w.item.x;
                    double new_y = w.item.y;
                    if (Math.fabs (new_x - old_x) > 0.1 || Math.fabs (new_y - old_y) > 0.1) {
                        if (history != null) {
                            history.push_and_execute (new MoveResizeCommand (
                                w.item, old_x, old_y, old_w, old_h, new_x, new_y, w.item.width, w.item.height
                            ));
                        }
                        slide_modified ();
                    }
                    queue_allocate ();
                    queue_draw ();
                });

                widget.resize_started.connect ((w, hid) => {
                    drag_orig_x = w.item.x;
                    drag_orig_y = w.item.y;
                    drag_orig_w = w.item.width;
                    drag_orig_h = w.item.height;
                    cached_x_snap_targets = collect_x_snap_targets (w.item);
                    cached_y_snap_targets = collect_y_snap_targets (w.item);
                });

                widget.resize_updated.connect ((w, hid, dx_px, dy_px, shift) => {
                    double s = (canvas_layout.scale > 0.0001) ? canvas_layout.scale : 0.0001;
                    apply_resize (w.item, hid, dx_px / s, dy_px / s, shift);
                    queue_allocate ();
                    queue_draw ();
                });

                widget.resize_finished.connect ((w, hid, old_x, old_y, old_w, old_h) => {
                    cached_x_snap_targets = null;
                    cached_y_snap_targets = null;
                    clear_snap_lines ();
                    if (Math.fabs (w.item.x - old_x) > 0.1
                        || Math.fabs (w.item.y - old_y) > 0.1
                        || Math.fabs (w.item.width - old_w) > 0.1
                        || Math.fabs (w.item.height - old_h) > 0.1) {
                        if (history != null) {
                            history.push_and_execute (new MoveResizeCommand (
                                w.item, old_x, old_y, old_w, old_h,
                                w.item.x, w.item.y, w.item.width, w.item.height
                            ));
                        }
                        slide_modified ();
                    }
                    queue_allocate ();
                    queue_draw ();
                });

                widget.set_parent (this);
                item_widgets.add (widget);
            }

            queue_allocate ();
            queue_draw ();
        }

        private void clear_snap_lines () {
            has_snap_x = false;
            has_snap_y = false;
        }

        private void apply_move_with_snap (CanvasItemModel item, double raw_x, double raw_y) {
            double[] x_targets = cached_x_snap_targets ?? collect_x_snap_targets (item);
            double[] y_targets = cached_y_snap_targets ?? collect_y_snap_targets (item);

            double best_dx = SNAP_THRESHOLD + 1.0;
            double snapped_x = raw_x;
            has_snap_x = false;

            double[] item_x_pts = { raw_x, raw_x + item.width / 2.0, raw_x + item.width };
            foreach (double target in x_targets) {
                foreach (double pt in item_x_pts) {
                    double diff = target - pt;
                    if (Math.fabs (diff) <= SNAP_THRESHOLD && Math.fabs (diff) < Math.fabs (best_dx)) {
                        best_dx = diff;
                        snapped_x = raw_x + diff;
                        has_snap_x = true;
                        snap_x_virtual = target;
                    }
                }
            }

            double best_dy = SNAP_THRESHOLD + 1.0;
            double snapped_y = raw_y;
            has_snap_y = false;

            double[] item_y_pts = { raw_y, raw_y + item.height / 2.0, raw_y + item.height };
            foreach (double target in y_targets) {
                foreach (double pt in item_y_pts) {
                    double diff = target - pt;
                    if (Math.fabs (diff) <= SNAP_THRESHOLD && Math.fabs (diff) < Math.fabs (best_dy)) {
                        best_dy = diff;
                        snapped_y = raw_y + diff;
                        has_snap_y = true;
                        snap_y_virtual = target;
                    }
                }
            }

            item.x = snapped_x;
            item.y = snapped_y;
        }

        private void apply_resize (
            CanvasItemModel item,
            int handle_id,
            double dx,
            double dy,
            bool shift_pressed
        ) {
            double x = drag_orig_x;
            double y = drag_orig_y;
            double w = drag_orig_w;
            double h = drag_orig_h;

            bool west = (handle_id == 1 || handle_id == 7 || handle_id == 8);
            bool east = (handle_id == 3 || handle_id == 4 || handle_id == 5);
            bool north = (handle_id == 1 || handle_id == 2 || handle_id == 3);
            bool south = (handle_id == 5 || handle_id == 6 || handle_id == 7);

            if (east) {
                w = Math.fmax (MIN_ITEM_SIZE, drag_orig_w + dx);
            } else if (west) {
                double new_w = Math.fmax (MIN_ITEM_SIZE, drag_orig_w - dx);
                x = drag_orig_x + (drag_orig_w - new_w);
                w = new_w;
            }

            if (south) {
                h = Math.fmax (MIN_ITEM_SIZE, drag_orig_h + dy);
            } else if (north) {
                double new_h = Math.fmax (MIN_ITEM_SIZE, drag_orig_h - dy);
                y = drag_orig_y + (drag_orig_h - new_h);
                h = new_h;
            }

            has_snap_x = false;
            has_snap_y = false;

            if (!shift_pressed) {
                double[] x_targets = cached_x_snap_targets ?? collect_x_snap_targets (item);
                double[] y_targets = cached_y_snap_targets ?? collect_y_snap_targets (item);

                if (east || west) {
                    double best_diff = SNAP_THRESHOLD + 1.0;
                    double snapped_x = x;
                    double snapped_w = w;
                    double right_edge = drag_orig_x + drag_orig_w;
                    double active_edge = east ? (x + w) : x;
                    double center_x = x + w / 2.0;

                    foreach (double target in x_targets) {
                        double edge_diff = target - active_edge;
                        if (Math.fabs (edge_diff) <= SNAP_THRESHOLD && Math.fabs (edge_diff) < Math.fabs (best_diff)) {
                            double cand_w = east ? (target - x) : (right_edge - target);
                            if (cand_w >= MIN_ITEM_SIZE) {
                                best_diff = edge_diff;
                                snapped_x = east ? x : target;
                                snapped_w = cand_w;
                                has_snap_x = true;
                                snap_x_virtual = target;
                            }
                        }

                        double center_diff = target - center_x;
                        if (Math.fabs (center_diff) <= SNAP_THRESHOLD && Math.fabs (center_diff) < Math.fabs (best_diff)) {
                            double cand_w = east ? (2.0 * (target - x)) : (2.0 * (right_edge - target));
                            if (cand_w >= MIN_ITEM_SIZE) {
                                best_diff = center_diff;
                                snapped_x = east ? x : (right_edge - cand_w);
                                snapped_w = cand_w;
                                has_snap_x = true;
                                snap_x_virtual = target;
                            }
                        }
                    }
                    x = snapped_x;
                    w = snapped_w;
                }

                if (south || north) {
                    double best_diff = SNAP_THRESHOLD + 1.0;
                    double snapped_y = y;
                    double snapped_h = h;
                    double bottom_edge = drag_orig_y + drag_orig_h;
                    double active_edge = south ? (y + h) : y;
                    double center_y = y + h / 2.0;

                    foreach (double target in y_targets) {
                        double edge_diff = target - active_edge;
                        if (Math.fabs (edge_diff) <= SNAP_THRESHOLD && Math.fabs (edge_diff) < Math.fabs (best_diff)) {
                            double cand_h = south ? (target - y) : (bottom_edge - target);
                            if (cand_h >= MIN_ITEM_SIZE) {
                                best_diff = edge_diff;
                                snapped_y = south ? y : target;
                                snapped_h = cand_h;
                                has_snap_y = true;
                                snap_y_virtual = target;
                            }
                        }

                        double center_diff = target - center_y;
                        if (Math.fabs (center_diff) <= SNAP_THRESHOLD && Math.fabs (center_diff) < Math.fabs (best_diff)) {
                            double cand_h = south ? (2.0 * (target - y)) : (2.0 * (bottom_edge - target));
                            if (cand_h >= MIN_ITEM_SIZE) {
                                best_diff = center_diff;
                                snapped_y = south ? y : (bottom_edge - cand_h);
                                snapped_h = cand_h;
                                has_snap_y = true;
                                snap_y_virtual = target;
                            }
                        }
                    }
                    y = snapped_y;
                    h = snapped_h;
                }
            } else if (drag_orig_h > 0.0 && drag_orig_w > 0.0) {
                double ratio = drag_orig_w / drag_orig_h;
                double min_w = Math.fmax (MIN_ITEM_SIZE, MIN_ITEM_SIZE * ratio);
                double min_h = Math.fmax (MIN_ITEM_SIZE, MIN_ITEM_SIZE / ratio);
                if ((east || west) && (north || south)) {
                    double norm_dx = Math.fabs (dx) / drag_orig_w;
                    double norm_dy = Math.fabs (dy) / drag_orig_h;
                    if (norm_dx >= norm_dy) {
                        w = Math.fmax (min_w, east ? (drag_orig_w + dx) : (drag_orig_w - dx));
                        h = w / ratio;
                    } else {
                        h = Math.fmax (min_h, south ? (drag_orig_h + dy) : (drag_orig_h - dy));
                        w = h * ratio;
                    }
                    x = west ? (drag_orig_x + (drag_orig_w - w)) : drag_orig_x;
                    y = north ? (drag_orig_y + (drag_orig_h - h)) : drag_orig_y;
                } else if (east || west) {
                    w = Math.fmax (min_w, w);
                    double target_h = w / ratio;
                    if (north) {
                        y = drag_orig_y + (drag_orig_h - target_h);
                    }
                    h = target_h;
                } else {
                    h = Math.fmax (min_h, h);
                    double target_w = h * ratio;
                    if (west) {
                        x = drag_orig_x + (drag_orig_w - target_w);
                    }
                    w = target_w;
                }
            }

            item.x = x;
            item.y = y;
            item.width = w;
            item.height = h;
        }

        private double[] collect_x_snap_targets (CanvasItemModel exclude) {
            int max_count = 3 + ((slide != null) ? slide.items.size * 3 : 0);
            double[] targets = new double[max_count];
            int idx = 0;
            targets[idx++] = canvas_layout.aspect_ratio.min_x ();
            targets[idx++] = 750.0;
            targets[idx++] = canvas_layout.aspect_ratio.max_x ();
            if (slide != null) {
                foreach (var other in slide.items) {
                    if (other == exclude) continue;
                    targets[idx++] = other.x;
                    targets[idx++] = other.x + other.width / 2.0;
                    targets[idx++] = other.x + other.width;
                }
            }
            return targets[0:idx];
        }

        private double[] collect_y_snap_targets (CanvasItemModel exclude) {
            int max_count = 3 + ((slide != null) ? slide.items.size * 3 : 0);
            double[] targets = new double[max_count];
            int idx = 0;
            targets[idx++] = 0.0;
            targets[idx++] = 750.0;
            targets[idx++] = 1500.0;
            if (slide != null) {
                foreach (var other in slide.items) {
                    if (other == exclude) continue;
                    targets[idx++] = other.y;
                    targets[idx++] = other.y + other.height / 2.0;
                    targets[idx++] = other.y + other.height;
                }
            }
            return targets[0:idx];
        }

        private bool handle_image_drop (GLib.File file, double wx, double wy) {
            string basename = file.get_basename () ?? "image.png";
            string low = basename.down ();
            if (!low.has_suffix (".png") && !low.has_suffix (".jpg") && !low.has_suffix (".jpeg")
                && !low.has_suffix (".webp") && !low.has_suffix (".gif") && !low.has_suffix (".svg")) {
                return false;
            }

            load_dropped_image_async.begin (file, basename, wx, wy);
            return true;
        }

        private async void load_dropped_image_async (GLib.File file, string basename, double wx, double wy) {
            string? path = file.get_path ();
            var target_slide = slide;
            var target_assets = current_assets;
            if (target_slide == null || target_assets == null) return;
            try {
                uint8[] contents;
                yield file.load_contents_async (null, out contents, null);
                var bytes = new GLib.Bytes (contents);
                string ext = "png";
                int dot = basename.last_index_of_char ('.');
                if (dot >= 0 && dot + 1 < basename.length) {
                    ext = basename.substring (dot + 1);
                }
                var entry = target_assets.add_bytes (bytes, ext);
                if (entry == null) return;

                canvas_layout.compute_metrics (get_width (), get_height ());
                double vx, vy;
                canvas_layout.widget_to_virtual (wx, wy, out vx, out vy);

                CanvasItemModel? placeholder = null;
                int placeholder_idx = -1;
                for (int i = target_slide.items.size - 1; i >= 0; i--) {
                    var candidate = target_slide.items[i];
                    if (candidate.item_type == CanvasItemType.SHAPE
                        && candidate.width >= 150.0 && candidate.height >= 150.0
                        && vx >= candidate.x && vx <= candidate.x + candidate.width
                        && vy >= candidate.y && vy <= candidate.y + candidate.height) {
                        placeholder = candidate;
                        placeholder_idx = i;
                        break;
                    }
                }

                var item = new CanvasItemModel (CanvasItemType.IMAGE);
                item.asset_id = entry.id;

                if (placeholder != null) {
                    item.x = placeholder.x;
                    item.y = placeholder.y;
                    item.width = placeholder.width;
                    item.height = placeholder.height;
                    item.border_radius = placeholder.border_radius;

                    if (history != null) {
                        var batch = new BatchCommand ("Replace Placeholder with Image");
                        batch.add (new RemoveItemCommand (target_slide, placeholder));
                        batch.add (new AddItemCommand (target_slide, item, placeholder_idx));
                        history.push_and_execute (batch);
                    } else {
                        target_slide.items.remove_at (placeholder_idx);
                        target_slide.items.insert (placeholder_idx, item);
                    }
                } else {
                    double max_w = 640.0;
                    double max_h = 420.0;
                    double item_w = max_w;
                    double item_h = max_h;
                    try {
                        var texture = Gdk.Texture.from_bytes (bytes);
                        int iw = texture.get_width ();
                        int ih = texture.get_height ();
                        if (iw > 0 && ih > 0) {
                            double s = Math.fmin (max_w / (double) iw, max_h / (double) ih);
                            item_w = (double) iw * s;
                            item_h = (double) ih * s;
                        }
                    } catch (GLib.Error e) {
                    }

                    item.width = item_w;
                    item.height = item_h;
                    item.x = vx - item.width / 2.0;
                    item.y = vy - item.height / 2.0;

                    if (history != null) {
                        history.push_and_execute (new AddItemCommand (target_slide, item));
                    } else {
                        target_slide.items.add (item);
                    }
                }

                if (slide == target_slide) {
                    rebuild_item_widgets ();
                    select_item (item);
                }
                slide_modified ();
            } catch (GLib.Error e) {
                warning ("Failed to load dropped image %s: %s", path ?? basename, e.message);
            }
        }

        protected override void size_allocate (int width, int height, int baseline) {
            base.size_allocate (width, height, baseline);
            foreach (var w in item_widgets) {
                w.scale = canvas_layout.scale;
            }
        }

        protected override void snapshot (Gtk.Snapshot snapshot) {
            int w = get_width ();
            int h = get_height ();
            if (w <= 0 || h <= 0) return;

            var rect = Graphene.Rect () {
                origin = Graphene.Point () { x = 0.0f, y = 0.0f },
                size = Graphene.Size () { width = (float) w, height = (float) h }
            };

            // Stage background
            Gdk.RGBA stage_rgba = _dark_stage
                ? Gdk.RGBA () { red = 0.118f, green = 0.118f, blue = 0.141f, alpha = 1.0f }
                : Gdk.RGBA () { red = 0.910f, green = 0.910f, blue = 0.925f, alpha = 1.0f };
            snapshot.append_color (stage_rgba, rect);

            // Slide surface
            double sx, sy, sw, sh;
            canvas_layout.get_slide_rect (w, h, out sx, out sy, out sw, out sh);

            // Subtle drop shadow
            var shadow_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = (float) sx + 2.0f, y = (float) sy + 4.0f },
                size = Graphene.Size () { width = (float) sw, height = (float) sh }
            };
            snapshot.append_color (
                Gdk.RGBA () { red = 0.0f, green = 0.0f, blue = 0.0f, alpha = 0.25f },
                shadow_rect
            );

            var slide_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = (float) sx, y = (float) sy },
                size = Graphene.Size () { width = (float) sw, height = (float) sh }
            };
            if (slide != null) {
                var cr = snapshot.append_cairo (slide_rect);
                CanvasRenderer.draw_background (cr, slide, sx, sy, sw, sh);
            } else {
                snapshot.append_color (
                    Gdk.RGBA () { red = 0.22f, green = 0.24f, blue = 0.25f, alpha = 1.0f },
                    slide_rect
                );
            }

            // Children (CanvasItemWidgets)
            base.snapshot (snapshot);

            // Snap hairlines (#E66100)
            if (has_snap_x || has_snap_y) {
                var guide_color = Gdk.RGBA () { red = 0.902f, green = 0.380f, blue = 0.0f, alpha = 0.95f };
                if (has_snap_x) {
                    double gx, gy;
                    canvas_layout.virtual_to_widget (snap_x_virtual, 0.0, out gx, out gy);
                    var vline = Graphene.Rect () {
                        origin = Graphene.Point () { x = (float) Math.round (gx), y = (float) sy },
                        size = Graphene.Size () { width = 1.0f, height = (float) sh }
                    };
                    snapshot.append_color (guide_color, vline);
                }
                if (has_snap_y) {
                    double gx, gy;
                    canvas_layout.virtual_to_widget (0.0, snap_y_virtual, out gx, out gy);
                    var hline = Graphene.Rect () {
                        origin = Graphene.Point () { x = (float) sx, y = (float) Math.round (gy) },
                        size = Graphene.Size () { width = (float) sw, height = 1.0f }
                    };
                    snapshot.append_color (guide_color, hline);
                }
            }
        }

        public override void dispose () {
            clear_item_widgets ();
            base.dispose ();
        }
    }
}
