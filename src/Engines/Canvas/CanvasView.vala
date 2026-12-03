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
            if (item != null) {
                grab_focus ();
            }
            if (selected_item == item) return;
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
                });

                widget.resize_updated.connect ((w, hid, dx_px, dy_px, shift) => {
                    double s = (canvas_layout.scale > 0.0001) ? canvas_layout.scale : 0.0001;
                    apply_resize (w.item, hid, dx_px / s, dy_px / s, shift);
                    queue_allocate ();
                    queue_draw ();
                });

                widget.resize_finished.connect ((w, hid, old_x, old_y, old_w, old_h) => {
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
            var x_targets = collect_x_snap_targets (item);
            var y_targets = collect_y_snap_targets (item);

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

            if (shift_pressed && drag_orig_h > 0.0 && drag_orig_w > 0.0) {
                double ratio = drag_orig_w / drag_orig_h;
                if (east || west) {
                    double target_h = Math.fmax (MIN_ITEM_SIZE, w / ratio);
                    if (north) {
                        y = drag_orig_y + (drag_orig_h - target_h);
                    }
                    h = target_h;
                } else {
                    double target_w = Math.fmax (MIN_ITEM_SIZE, h * ratio);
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

        private Gee.ArrayList<double?> collect_x_snap_targets (CanvasItemModel exclude) {
            var targets = new Gee.ArrayList<double?> ();
            targets.add (canvas_layout.aspect_ratio.min_x ());
            targets.add (750.0);
            targets.add (canvas_layout.aspect_ratio.max_x ());
            if (slide != null) {
                foreach (var other in slide.items) {
                    if (other == exclude) continue;
                    targets.add (other.x);
                    targets.add (other.x + other.width / 2.0);
                    targets.add (other.x + other.width);
                }
            }
            return targets;
        }

        private Gee.ArrayList<double?> collect_y_snap_targets (CanvasItemModel exclude) {
            var targets = new Gee.ArrayList<double?> ();
            targets.add (0.0);
            targets.add (750.0);
            targets.add (1500.0);
            if (slide != null) {
                foreach (var other in slide.items) {
                    if (other == exclude) continue;
                    targets.add (other.y);
                    targets.add (other.y + other.height / 2.0);
                    targets.add (other.y + other.height);
                }
            }
            return targets;
        }

        private bool handle_image_drop (GLib.File file, double wx, double wy) {
            string? path = file.get_path ();
            string basename = file.get_basename () ?? "image.png";
            string low = basename.down ();
            if (!low.has_suffix (".png") && !low.has_suffix (".jpg") && !low.has_suffix (".jpeg")
                && !low.has_suffix (".webp") && !low.has_suffix (".gif") && !low.has_suffix (".svg")) {
                return false;
            }

            try {
                uint8[] contents;
                file.load_contents (null, out contents, null);
                var bytes = new GLib.Bytes (contents);
                string ext = "png";
                int dot = basename.last_index_of_char ('.');
                if (dot >= 0 && dot + 1 < basename.length) {
                    ext = basename.substring (dot + 1);
                }
                var entry = current_assets.add_bytes (bytes, ext);
                if (entry == null) return false;

                canvas_layout.compute_metrics (get_width (), get_height ());
                double vx, vy;
                canvas_layout.widget_to_virtual (wx, wy, out vx, out vy);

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

                var item = new CanvasItemModel (CanvasItemType.IMAGE);
                item.asset_id = entry.id;
                item.width = item_w;
                item.height = item_h;
                item.x = vx - item.width / 2.0;
                item.y = vy - item.height / 2.0;

                if (history != null) {
                    history.push_and_execute (new AddItemCommand (slide, item));
                } else {
                    slide.items.add (item);
                }

                rebuild_item_widgets ();
                select_item (item);
                slide_modified ();
                return true;
            } catch (GLib.Error e) {
                warning ("Failed to load dropped image %s: %s", path ?? basename, e.message);
                return false;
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
            var cr = snapshot.append_cairo (rect);

            // Stage background
            if (_dark_stage) {
                cr.set_source_rgba (0.118, 0.118, 0.141, 1.0);
            } else {
                cr.set_source_rgba (0.910, 0.910, 0.925, 1.0);
            }
            cr.paint ();

            // Slide surface
            double sx, sy, sw, sh;
            canvas_layout.get_slide_rect (w, h, out sx, out sy, out sw, out sh);

            // Subtle drop shadow
            cr.save ();
            cr.rectangle (sx + 2.0, sy + 4.0, sw, sh);
            cr.set_source_rgba (0.0, 0.0, 0.0, 0.25);
            cr.fill ();
            cr.restore ();

            if (slide != null) {
                CanvasRenderer.draw_background (cr, slide, sx, sy, sw, sh);
            } else {
                cr.set_source_rgba (0.22, 0.24, 0.25, 1.0);
                cr.rectangle (sx, sy, sw, sh);
                cr.fill ();
            }

            // Children (CanvasItemWidgets)
            base.snapshot (snapshot);

            // Snap hairlines (#E66100)
            if (has_snap_x || has_snap_y) {
                var guide_cr = snapshot.append_cairo (rect);
                guide_cr.set_source_rgba (0.902, 0.380, 0.0, 0.95); // #E66100
                guide_cr.set_line_width (1.0);
                if (has_snap_x) {
                    double gx, gy;
                    canvas_layout.virtual_to_widget (snap_x_virtual, 0.0, out gx, out gy);
                    guide_cr.move_to (Math.round (gx) + 0.5, sy);
                    guide_cr.line_to (Math.round (gx) + 0.5, sy + sh);
                    guide_cr.stroke ();
                }
                if (has_snap_y) {
                    double gx, gy;
                    canvas_layout.virtual_to_widget (0.0, snap_y_virtual, out gx, out gy);
                    guide_cr.move_to (sx, Math.round (gy) + 0.5);
                    guide_cr.line_to (sx + sw, Math.round (gy) + 0.5);
                    guide_cr.stroke ();
                }
            }
        }

        public override void dispose () {
            clear_item_widgets ();
            base.dispose ();
        }
    }
}
