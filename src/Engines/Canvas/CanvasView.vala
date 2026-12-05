/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Canvas {

    public class RotateItemCommand : UndoableCommand {
        private CanvasItemModel item;
        private double old_rot;
        private double new_rot;

        public RotateItemCommand (CanvasItemModel item, double old_rot, double new_rot) {
            base ("Rotate Item");
            this.item = item;
            this.old_rot = old_rot;
            this.new_rot = new_rot;
        }

        public override void execute () {
            item.rotation_deg = new_rot;
        }

        public override void undo () {
            item.rotation_deg = old_rot;
        }
    }

    public class LockItemCommand : UndoableCommand {
        private CanvasItemModel item;
        private bool old_locked;
        private bool new_locked;

        public LockItemCommand (CanvasItemModel item, bool new_locked) {
            base (new_locked ? "Lock Item" : "Unlock Item");
            this.item = item;
            this.old_locked = item.locked;
            this.new_locked = new_locked;
        }

        public override void execute () {
            item.locked = new_locked;
        }

        public override void undo () {
            item.locked = old_locked;
        }
    }

    public class ReorderItemsCommand : UndoableCommand {
        private SlideModel slide;
        private Gee.ArrayList<CanvasItemModel> old_order;
        private Gee.ArrayList<CanvasItemModel> new_order;

        public ReorderItemsCommand (
            SlideModel slide,
            Gee.ArrayList<CanvasItemModel> old_order,
            Gee.ArrayList<CanvasItemModel> new_order
        ) {
            base ("Reorder Items");
            this.slide = slide;
            this.old_order = new Gee.ArrayList<CanvasItemModel> ();
            this.old_order.add_all (old_order);
            this.new_order = new Gee.ArrayList<CanvasItemModel> ();
            this.new_order.add_all (new_order);
        }

        public override void execute () {
            slide.items.clear ();
            slide.items.add_all (new_order);
        }

        public override void undo () {
            slide.items.clear ();
            slide.items.add_all (old_order);
        }
    }

    public class CanvasView : Gtk.Widget {
        private const double MIN_ITEM_SIZE = 40.0;
        private const double SNAP_THRESHOLD = 8.0;

        private struct SpacingSpan {
            public double x1;
            public double y1;
            public double x2;
            public double y2;
        }

        private struct SizeGuideRect {
            public double x;
            public double y;
            public double w;
            public double h;
            public bool is_width;
        }

        private CanvasLayout canvas_layout;
        private AssetStore? current_assets = null;
        private Gee.ArrayList<CanvasItemWidget> item_widgets = new Gee.ArrayList<CanvasItemWidget> ();
        private Gee.HashMap<string, Gdk.Texture> master_tex_cache = new Gee.HashMap<string, Gdk.Texture> ();
        private ulong settings_changed_id = 0;

        private bool has_snap_x = false;
        private double snap_x_virtual = 0.0;
        private bool has_snap_y = false;
        private double snap_y_virtual = 0.0;

        private Gee.ArrayList<SpacingSpan?> spacing_guides = new Gee.ArrayList<SpacingSpan?> ();
        private Gee.ArrayList<SizeGuideRect?> size_guides = new Gee.ArrayList<SizeGuideRect?> ();

        private double drag_orig_x = 0.0;
        private double drag_orig_y = 0.0;
        private double drag_orig_w = 0.0;
        private double drag_orig_h = 0.0;
        private double drag_orig_rot = 0.0;
        private Gee.HashMap<CanvasItemModel, double?> multi_drag_orig_x = new Gee.HashMap<CanvasItemModel, double?> ();
        private Gee.HashMap<CanvasItemModel, double?> multi_drag_orig_y = new Gee.HashMap<CanvasItemModel, double?> ();
        private double[]? cached_x_snap_targets = null;
        private double[]? cached_y_snap_targets = null;

        private bool marquee_active = false;
        private bool marquee_additive = false;
        private double marquee_start_x = 0.0;
        private double marquee_start_y = 0.0;
        private double marquee_cur_x = 0.0;
        private double marquee_cur_y = 0.0;
        private Gee.ArrayList<CanvasItemModel> marquee_base_selection = new Gee.ArrayList<CanvasItemModel> ();

        private SlideModel? _slide = null;
        public Presentation? presentation { get; set; default = null; }
        public SlideModel? slide { get { return _slide; } }
        public HistoryManager? history { get; set; default = null; }

        public Gee.ArrayList<CanvasItemModel> selected_items { get; private set; }
        public CanvasItemModel? selected_item {
            owned get {
                return (selected_items.size > 0) ? selected_items[selected_items.size - 1] : null;
            }
            set {
                select_item (value);
            }
        }

        private bool _dark_stage = true;
        public bool dark_stage {
            get { return _dark_stage; }
            set {
                _dark_stage = value;
                queue_draw ();
            }
        }

        public signal void selection_changed (CanvasItemModel? item);
        public signal void multi_selection_changed (Gee.ArrayList<CanvasItemModel> items);
        public signal void slide_modified ();

        construct {
            hexpand = true;
            vexpand = true;
            focusable = true;
            selected_items = new Gee.ArrayList<CanvasItemModel> ();

            canvas_layout = new CanvasLayout ();
            set_layout_manager (canvas_layout);

            settings_changed_id = Belfalas.Services.Settings.get_default ().appearance_changed.connect (() => {
                queue_draw ();
            });

            // Background click deselect & rubber-band marquee selection
            var marquee_drag = new Gtk.GestureDrag ();
            marquee_drag.set_button (Gdk.BUTTON_PRIMARY);
            marquee_drag.set_propagation_phase (Gtk.PropagationPhase.BUBBLE);
            marquee_drag.drag_begin.connect ((x, y) => {
                var picked = pick (x, y, Gtk.PickFlags.DEFAULT);
                if (picked != this) {
                    marquee_active = false;
                    return;
                }
                grab_focus ();
                var state = marquee_drag.get_current_event_state ();
                marquee_additive = (state & (Gdk.ModifierType.SHIFT_MASK | Gdk.ModifierType.CONTROL_MASK)) != 0;
                marquee_active = true;
                marquee_start_x = x;
                marquee_start_y = y;
                marquee_cur_x = x;
                marquee_cur_y = y;
                marquee_base_selection.clear ();
                if (marquee_additive) {
                    marquee_base_selection.add_all (selected_items);
                } else {
                    select_item (null);
                }
            });
            marquee_drag.drag_update.connect ((offset_x, offset_y) => {
                if (!marquee_active || slide == null) return;
                marquee_cur_x = marquee_start_x + offset_x;
                marquee_cur_y = marquee_start_y + offset_y;

                double x1_w = Math.fmin (marquee_start_x, marquee_cur_x);
                double y1_w = Math.fmin (marquee_start_y, marquee_cur_y);
                double x2_w = Math.fmax (marquee_start_x, marquee_cur_x);
                double y2_w = Math.fmax (marquee_start_y, marquee_cur_y);

                if (x2_w - x1_w > 3.0 || y2_w - y1_w > 3.0) {
                    canvas_layout.compute_metrics (get_width (), get_height ());
                    double vx1, vy1, vx2, vy2;
                    canvas_layout.widget_to_virtual (x1_w, y1_w, out vx1, out vy1);
                    canvas_layout.widget_to_virtual (x2_w, y2_w, out vx2, out vy2);

                    var hit = new Gee.ArrayList<CanvasItemModel> ();
                    if (marquee_additive) {
                        hit.add_all (marquee_base_selection);
                    }
                    foreach (var it in slide.items) {
                        bool intersects = (it.x <= vx2 && (it.x + it.width) >= vx1
                            && it.y <= vy2 && (it.y + it.height) >= vy1);
                        if (intersects && !hit.contains (it)) {
                            hit.add (it);
                        }
                    }
                    apply_selection_list (hit);
                }
                queue_draw ();
            });
            marquee_drag.drag_end.connect ((offset_x, offset_y) => {
                if (!marquee_active) return;
                marquee_active = false;
                marquee_base_selection.clear ();
                queue_draw ();
            });
            add_controller (marquee_drag);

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
                    if (selected_items.size > 0) {
                        select_item (null);
                        return true;
                    }
                    return false;
                }
                if (selected_items.size > 0 && slide != null) {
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

                    var batch = new BatchCommand ("Nudge Items");
                    bool any_moved = false;
                    foreach (var it in selected_items) {
                        if (it.locked) continue;
                        any_moved = true;
                        if (history != null) {
                            batch.add (new MoveResizeCommand (
                                it, it.x, it.y, it.width, it.height,
                                it.x + dx, it.y + dy, it.width, it.height
                            ));
                        } else {
                            it.x += dx;
                            it.y += dy;
                        }
                    }
                    if (!any_moved) return true;
                    if (history != null && !batch.is_empty ()) {
                        history.push_and_execute (batch);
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
            master_tex_cache.clear ();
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

        private void sync_widget_selection_states () {
            foreach (var w in item_widgets) {
                w.selected = selected_items.contains (w.item);
            }
        }

        private void emit_selection_signals () {
            selection_changed (selected_item);
            var copy = new Gee.ArrayList<CanvasItemModel> ();
            copy.add_all (selected_items);
            multi_selection_changed (copy);
        }

        private void apply_selection_list (Gee.ArrayList<CanvasItemModel> items) {
            bool same = (items.size == selected_items.size);
            if (same) {
                for (int i = 0; i < items.size; i++) {
                    if (items[i] != selected_items[i]) {
                        same = false;
                        break;
                    }
                }
            }
            if (same) return;

            selected_items.clear ();
            selected_items.add_all (items);
            if (selected_items.size > 0) {
                grab_focus ();
            }
            sync_widget_selection_states ();
            emit_selection_signals ();
            queue_draw ();
        }

        public void select_item (CanvasItemModel? item) {
            if (item == null) {
                if (selected_items.size == 0) return;
                selected_items.clear ();
                sync_widget_selection_states ();
                emit_selection_signals ();
                queue_draw ();
                return;
            }
            if (selected_items.size == 1 && selected_items[0] == item) {
                return;
            }
            grab_focus ();
            selected_items.clear ();
            selected_items.add (item);
            sync_widget_selection_states ();
            emit_selection_signals ();
            queue_draw ();
        }

        public void toggle_select_item (CanvasItemModel item) {
            grab_focus ();
            if (selected_items.contains (item)) {
                selected_items.remove (item);
            } else {
                selected_items.add (item);
            }
            sync_widget_selection_states ();
            emit_selection_signals ();
            queue_draw ();
        }

        public void select_items (Gee.ArrayList<CanvasItemModel> items) {
            apply_selection_list (items);
        }

        public void delete_selected_item () {
            if (slide == null || selected_items.size == 0) return;
            var targets = new Gee.ArrayList<CanvasItemModel> ();
            foreach (var it in selected_items) {
                if (!it.locked) {
                    targets.add (it);
                }
            }
            if (targets.size == 0) return;

            var remaining = new Gee.ArrayList<CanvasItemModel> ();
            foreach (var it in selected_items) {
                if (it.locked) remaining.add (it);
            }
            apply_selection_list (remaining);

            if (history != null) {
                if (targets.size == 1) {
                    history.push_and_execute (new RemoveItemCommand (slide, targets[0]));
                } else {
                    var batch = new BatchCommand ("Delete Items");
                    foreach (var t in targets) {
                        batch.add (new RemoveItemCommand (slide, t));
                    }
                    history.push_and_execute (batch);
                }
            } else {
                foreach (var t in targets) {
                    slide.items.remove (t);
                }
            }
            rebuild_item_widgets ();
            slide_modified ();
        }

        public void set_selected_locked (bool locked) {
            if (slide == null || selected_items.size == 0) return;
            var batch = new BatchCommand (locked ? "Lock Items" : "Unlock Items");
            bool changed = false;
            foreach (var it in selected_items) {
                if (it.locked != locked) {
                    changed = true;
                    if (history != null) {
                        batch.add (new LockItemCommand (it, locked));
                    } else {
                        it.locked = locked;
                    }
                }
            }
            if (!changed) return;
            if (history != null && !batch.is_empty ()) {
                history.push_and_execute (batch);
            }
            foreach (var w in item_widgets) {
                if (selected_items.contains (w.item)) {
                    w.refresh_handles ();
                }
            }
            queue_draw ();
            slide_modified ();
        }

        public void group_selected () {
            if (slide == null || selected_items.size < 2) return;

            var targets = new Gee.ArrayList<CanvasItemModel> ();
            foreach (var it in slide.items) {
                if (selected_items.contains (it) && !it.locked) {
                    targets.add (it);
                }
            }
            if (targets.size < 2) return;

            double min_x = double.MAX;
            double min_y = double.MAX;
            double max_x = -double.MAX;
            double max_y = -double.MAX;
            int insert_idx = 0;

            foreach (var it in targets) {
                min_x = Math.fmin (min_x, it.x);
                min_y = Math.fmin (min_y, it.y);
                max_x = Math.fmax (max_x, it.x + it.width);
                max_y = Math.fmax (max_y, it.y + it.height);
                int idx = slide.items.index_of (it);
                if (idx > insert_idx) insert_idx = idx;
            }

            var group = new CanvasItemModel (CanvasItemType.GROUP);
            group.x = min_x;
            group.y = min_y;
            group.width = Math.fmax (MIN_ITEM_SIZE, max_x - min_x);
            group.height = Math.fmax (MIN_ITEM_SIZE, max_y - min_y);

            foreach (var it in targets) {
                var child = it.clone_item (false);
                child.x = it.x - min_x;
                child.y = it.y - min_y;
                group.children.add (child);
            }

            int final_idx = (insert_idx - (targets.size - 1)).clamp (0, slide.items.size);
            if (history != null) {
                var batch = new BatchCommand ("Group Items");
                foreach (var it in targets) {
                    batch.add (new RemoveItemCommand (slide, it));
                }
                batch.add (new AddItemCommand (slide, group, final_idx));
                history.push_and_execute (batch);
            } else {
                foreach (var it in targets) {
                    slide.items.remove (it);
                }
                slide.items.insert (final_idx.clamp (0, slide.items.size), group);
            }

            rebuild_item_widgets ();
            select_item (group);
            slide_modified ();
        }

        public void ungroup_selected () {
            if (slide == null || selected_item == null) return;
            var group = selected_item;
            if (group.item_type != CanvasItemType.GROUP || group.locked) return;

            int group_idx = slide.items.index_of (group);
            if (group_idx < 0) return;

            var ungrouped = new Gee.ArrayList<CanvasItemModel> ();
            foreach (var ch in group.children) {
                var copy = ch.clone_item (false);
                copy.x += group.x;
                copy.y += group.y;
                ungrouped.add (copy);
            }

            if (history != null) {
                var batch = new BatchCommand ("Ungroup Items");
                batch.add (new RemoveItemCommand (slide, group));
                for (int i = 0; i < ungrouped.size; i++) {
                    batch.add (new AddItemCommand (slide, ungrouped[i], group_idx + i));
                }
                history.push_and_execute (batch);
            } else {
                slide.items.remove (group);
                for (int i = 0; i < ungrouped.size; i++) {
                    slide.items.insert ((group_idx + i).clamp (0, slide.items.size), ungrouped[i]);
                }
            }

            rebuild_item_widgets ();
            apply_selection_list (ungrouped);
            slide_modified ();
        }

        public void bring_forward () {
            reorder_selected (1);
        }

        public void send_backward () {
            reorder_selected (-1);
        }

        public void bring_to_front () {
            reorder_selected (int.MAX);
        }

        public void send_to_back () {
            reorder_selected (int.MIN);
        }

        private void reorder_selected (int delta) {
            if (slide == null || selected_items.size == 0 || slide.items.size < 2) return;

            var old_order = new Gee.ArrayList<CanvasItemModel> ();
            old_order.add_all (slide.items);

            var new_order = new Gee.ArrayList<CanvasItemModel> ();
            new_order.add_all (slide.items);

            if (delta == int.MAX) {
                var moving = new Gee.ArrayList<CanvasItemModel> ();
                foreach (var it in old_order) {
                    if (selected_items.contains (it)) moving.add (it);
                }
                foreach (var it in moving) {
                    new_order.remove (it);
                    new_order.add (it);
                }
            } else if (delta == int.MIN) {
                var moving = new Gee.ArrayList<CanvasItemModel> ();
                foreach (var it in old_order) {
                    if (selected_items.contains (it)) moving.add (it);
                }
                for (int i = moving.size - 1; i >= 0; i--) {
                    new_order.remove (moving[i]);
                    new_order.insert (0, moving[i]);
                }
            } else if (delta > 0) {
                for (int i = new_order.size - 2; i >= 0; i--) {
                    if (selected_items.contains (new_order[i]) && !selected_items.contains (new_order[i + 1])) {
                        var tmp = new_order[i];
                        new_order[i] = new_order[i + 1];
                        new_order[i + 1] = tmp;
                    }
                }
            } else if (delta < 0) {
                for (int i = 1; i < new_order.size; i++) {
                    if (selected_items.contains (new_order[i]) && !selected_items.contains (new_order[i - 1])) {
                        var tmp = new_order[i];
                        new_order[i] = new_order[i - 1];
                        new_order[i - 1] = tmp;
                    }
                }
            }

            bool changed = false;
            for (int i = 0; i < old_order.size; i++) {
                if (old_order[i] != new_order[i]) {
                    changed = true;
                    break;
                }
            }
            if (!changed) return;

            if (history != null) {
                history.push_and_execute (new ReorderItemsCommand (slide, old_order, new_order));
            } else {
                slide.items.clear ();
                slide.items.add_all (new_order);
            }

            sync_child_z_order ();
            queue_draw ();
            slide_modified ();
        }

        private void sync_child_z_order () {
            if (slide == null) return;
            var widget_map = new Gee.HashMap<CanvasItemModel, CanvasItemWidget> ();
            foreach (var w in item_widgets) {
                widget_map[w.item] = w;
            }
            item_widgets.clear ();
            Gtk.Widget? prev = null;
            foreach (var item in slide.items) {
                var w = widget_map.get (item);
                if (w != null) {
                    w.insert_after (this, prev);
                    prev = w;
                    item_widgets.add (w);
                }
            }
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
                    case CanvasItemType.EQUATION:
                    case CanvasItemType.TABLE:
                    case CanvasItemType.CHART:
                    case CanvasItemType.AUDIO:
                    case CanvasItemType.VIDEO:
                        widget = new RichItemWidget (item);
                        break;
                    case CanvasItemType.GROUP:
                        widget = new GroupItemWidget (item);
                        break;
                    case CanvasItemType.TEXT:
                    default:
                        var text_w = new TextItemWidget (item);
                        text_w.text_committed.connect ((model, old_txt, new_txt) => {
                            if (history != null) {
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
                widget.selected = selected_items.contains (item);

                widget.item_selected_with_modifiers.connect ((w, toggle) => {
                    if (toggle) {
                        toggle_select_item (w.item);
                    } else if (!selected_items.contains (w.item)) {
                        select_item (w.item);
                    }
                });

                widget.move_started.connect ((w) => {
                    drag_orig_x = w.item.x;
                    drag_orig_y = w.item.y;
                    drag_orig_w = w.item.width;
                    drag_orig_h = w.item.height;
                    multi_drag_orig_x.clear ();
                    multi_drag_orig_y.clear ();
                    foreach (var sel in selected_items) {
                        if (!sel.locked) {
                            multi_drag_orig_x[sel] = sel.x;
                            multi_drag_orig_y[sel] = sel.y;
                        }
                    }
                    cached_x_snap_targets = collect_x_snap_targets (w.item);
                    cached_y_snap_targets = collect_y_snap_targets (w.item);
                });

                widget.move_updated.connect ((w, dx_px, dy_px) => {
                    if (w.item.locked) return;
                    double s = (canvas_layout.scale > 0.0001) ? canvas_layout.scale : 0.0001;
                    double raw_x = drag_orig_x + dx_px / s;
                    double raw_y = drag_orig_y + dy_px / s;
                    apply_move_with_snap (w.item, raw_x, raw_y);

                    double delta_x = w.item.x - drag_orig_x;
                    double delta_y = w.item.y - drag_orig_y;
                    foreach (var sel in selected_items) {
                        if (sel == w.item || sel.locked) continue;
                        double? ox = multi_drag_orig_x.get (sel);
                        double? oy = multi_drag_orig_y.get (sel);
                        if (ox != null && oy != null) {
                            sel.x = ox + delta_x;
                            sel.y = oy + delta_y;
                        }
                    }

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
                            if (selected_items.size <= 1) {
                                history.push_and_execute (new MoveResizeCommand (
                                    w.item, old_x, old_y, old_w, old_h, new_x, new_y, w.item.width, w.item.height
                                ));
                            } else {
                                var batch = new BatchCommand ("Move Items");
                                foreach (var sel in selected_items) {
                                    if (sel.locked) continue;
                                    double? ox = multi_drag_orig_x.get (sel);
                                    double? oy = multi_drag_orig_y.get (sel);
                                    if (ox != null && oy != null) {
                                        batch.add (new MoveResizeCommand (
                                            sel, ox, oy, sel.width, sel.height,
                                            sel.x, sel.y, sel.width, sel.height
                                        ));
                                    }
                                }
                                if (!batch.is_empty ()) {
                                    history.push_and_execute (batch);
                                }
                            }
                        }
                        slide_modified ();
                    }
                    multi_drag_orig_x.clear ();
                    multi_drag_orig_y.clear ();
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
                    if (w.item.locked) return;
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

                widget.rotate_started.connect ((w) => {
                    drag_orig_rot = w.item.rotation_deg;
                });

                widget.rotate_updated.connect ((w, delta_deg, shift) => {
                    if (w.item.locked) return;
                    double raw_rot = drag_orig_rot + delta_deg;
                    if (shift) {
                        raw_rot = Math.round (raw_rot / 15.0) * 15.0;
                    }
                    raw_rot = Math.fmod (raw_rot, 360.0);
                    if (raw_rot > 180.0) raw_rot -= 360.0;
                    if (raw_rot < -180.0) raw_rot += 360.0;
                    w.item.rotation_deg = raw_rot;
                    queue_allocate ();
                    queue_draw ();
                });

                widget.rotate_finished.connect ((w, old_rot) => {
                    if (Math.fabs (w.item.rotation_deg - old_rot) > 0.05) {
                        if (history != null) {
                            history.push_and_execute (new RotateItemCommand (w.item, old_rot, w.item.rotation_deg));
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
            spacing_guides.clear ();
            size_guides.clear ();
        }

        private void apply_move_with_snap (CanvasItemModel item, double raw_x, double raw_y) {
            double[] x_targets = cached_x_snap_targets ?? collect_x_snap_targets (item);
            double[] y_targets = cached_y_snap_targets ?? collect_y_snap_targets (item);

            double best_dx = SNAP_THRESHOLD + 1.0;
            double snapped_x = raw_x;
            has_snap_x = false;
            spacing_guides.clear ();
            size_guides.clear ();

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

            // Horizontal equal-spacing distribution guides
            SpacingSpan? h_span1 = null;
            SpacingSpan? h_span2 = null;
            if (slide != null && slide.items.size >= 3) {
                var others = collect_non_selected_items (item);
                others.sort ((a, b) => (a.x < b.x) ? -1 : (a.x > b.x ? 1 : 0));
                for (int i = 0; i < others.size; i++) {
                    var a = others[i];
                    for (int j = i + 1; j < others.size; j++) {
                        var b = others[j];
                        double a_right = a.x + a.width;
                        double b_left = b.x;
                        double b_right = b.x + b.width;
                        if (b_left <= a_right + 1.0) continue;

                        double mid_y = raw_y + item.height * 0.5;
                        // Case 1: item between A and B
                        double gap_mid = (b_left - a_right - item.width) / 2.0;
                        if (gap_mid > 2.0) {
                            double cand = a_right + gap_mid;
                            double diff = cand - raw_x;
                            if (Math.fabs (diff) <= SNAP_THRESHOLD && Math.fabs (diff) < Math.fabs (best_dx)) {
                                best_dx = diff;
                                snapped_x = cand;
                                h_span1 = SpacingSpan () { x1 = a_right, y1 = mid_y, x2 = cand, y2 = mid_y };
                                h_span2 = SpacingSpan () { x1 = cand + item.width, y1 = mid_y, x2 = b_left, y2 = mid_y };
                            }
                        }
                        // Case 2: item right of B
                        double gap_ab = b_left - a_right;
                        double cand_r = b_right + gap_ab;
                        double diff_r = cand_r - raw_x;
                        if (Math.fabs (diff_r) <= SNAP_THRESHOLD && Math.fabs (diff_r) < Math.fabs (best_dx)) {
                            best_dx = diff_r;
                            snapped_x = cand_r;
                            double bar_y = (a.y + a.height * 0.5 + b.y + b.height * 0.5) * 0.5;
                            h_span1 = SpacingSpan () { x1 = a_right, y1 = bar_y, x2 = b_left, y2 = bar_y };
                            h_span2 = SpacingSpan () { x1 = b_right, y1 = mid_y, x2 = cand_r, y2 = mid_y };
                        }
                        // Case 3: item left of A
                        double cand_l = a.x - gap_ab - item.width;
                        double diff_l = cand_l - raw_x;
                        if (Math.fabs (diff_l) <= SNAP_THRESHOLD && Math.fabs (diff_l) < Math.fabs (best_dx)) {
                            best_dx = diff_l;
                            snapped_x = cand_l;
                            double bar_y = (a.y + a.height * 0.5 + b.y + b.height * 0.5) * 0.5;
                            h_span1 = SpacingSpan () { x1 = cand_l + item.width, y1 = mid_y, x2 = a.x, y2 = mid_y };
                            h_span2 = SpacingSpan () { x1 = a_right, y1 = bar_y, x2 = b_left, y2 = bar_y };
                        }
                    }
                }
            }
            if (h_span1 != null && h_span2 != null) {
                has_snap_x = false;
                spacing_guides.add (h_span1);
                spacing_guides.add (h_span2);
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

            // Vertical equal-spacing distribution guides
            SpacingSpan? v_span1 = null;
            SpacingSpan? v_span2 = null;
            if (slide != null && slide.items.size >= 3) {
                var others = collect_non_selected_items (item);
                others.sort ((a, b) => (a.y < b.y) ? -1 : (a.y > b.y ? 1 : 0));
                for (int i = 0; i < others.size; i++) {
                    var a = others[i];
                    for (int j = i + 1; j < others.size; j++) {
                        var b = others[j];
                        double a_bot = a.y + a.height;
                        double b_top = b.y;
                        double b_bot = b.y + b.height;
                        if (b_top <= a_bot + 1.0) continue;

                        double mid_x = raw_x + item.width * 0.5;
                        double gap_mid = (b_top - a_bot - item.height) / 2.0;
                        if (gap_mid > 2.0) {
                            double cand = a_bot + gap_mid;
                            double diff = cand - raw_y;
                            if (Math.fabs (diff) <= SNAP_THRESHOLD && Math.fabs (diff) < Math.fabs (best_dy)) {
                                best_dy = diff;
                                snapped_y = cand;
                                v_span1 = SpacingSpan () { x1 = mid_x, y1 = a_bot, x2 = mid_x, y2 = cand };
                                v_span2 = SpacingSpan () { x1 = mid_x, y1 = cand + item.height, x2 = mid_x, y2 = b_top };
                            }
                        }
                        double gap_ab = b_top - a_bot;
                        double cand_b = b_bot + gap_ab;
                        double diff_b = cand_b - raw_y;
                        if (Math.fabs (diff_b) <= SNAP_THRESHOLD && Math.fabs (diff_b) < Math.fabs (best_dy)) {
                            best_dy = diff_b;
                            snapped_y = cand_b;
                            double bar_x = (a.x + a.width * 0.5 + b.x + b.width * 0.5) * 0.5;
                            v_span1 = SpacingSpan () { x1 = bar_x, y1 = a_bot, x2 = bar_x, y2 = b_top };
                            v_span2 = SpacingSpan () { x1 = mid_x, y1 = b_bot, x2 = mid_x, y2 = cand_b };
                        }
                        double cand_t = a.y - gap_ab - item.height;
                        double diff_t = cand_t - raw_y;
                        if (Math.fabs (diff_t) <= SNAP_THRESHOLD && Math.fabs (diff_t) < Math.fabs (best_dy)) {
                            best_dy = diff_t;
                            snapped_y = cand_t;
                            double bar_x = (a.x + a.width * 0.5 + b.x + b.width * 0.5) * 0.5;
                            v_span1 = SpacingSpan () { x1 = mid_x, y1 = cand_t + item.height, x2 = mid_x, y2 = a.y };
                            v_span2 = SpacingSpan () { x1 = bar_x, y1 = a_bot, x2 = bar_x, y2 = b_top };
                        }
                    }
                }
            }
            if (v_span1 != null && v_span2 != null) {
                has_snap_y = false;
                spacing_guides.add (v_span1);
                spacing_guides.add (v_span2);
            }

            var settings = Belfalas.Services.Settings.get_default ();
            if (settings.snap_to_grid) {
                double gs = (double) settings.grid_size.clamp (8, 128);
                if (!has_snap_x && h_span1 == null) {
                    snapped_x = Math.round (raw_x / gs) * gs;
                }
                if (!has_snap_y && v_span1 == null) {
                    snapped_y = Math.round (raw_y / gs) * gs;
                }
            }

            item.x = snapped_x;
            item.y = snapped_y;
        }

        private Gee.ArrayList<CanvasItemModel> collect_non_selected_items (CanvasItemModel exclude) {
            var list = new Gee.ArrayList<CanvasItemModel> ();
            if (slide == null) return list;
            foreach (var other in slide.items) {
                if (other == exclude || selected_items.contains (other)) continue;
                list.add (other);
            }
            return list;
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
            spacing_guides.clear ();
            size_guides.clear ();

            var settings = Belfalas.Services.Settings.get_default ();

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

                    // Size-matching width guide
                    CanvasItemModel? matched_w_peer = null;
                    if (slide != null) {
                        foreach (var other in slide.items) {
                            if (other == item) continue;
                            double w_diff = other.width - w;
                            if (Math.fabs (w_diff) <= SNAP_THRESHOLD && Math.fabs (w_diff) < Math.fabs (best_diff) && other.width >= MIN_ITEM_SIZE) {
                                best_diff = w_diff;
                                snapped_w = other.width;
                                snapped_x = east ? x : (right_edge - snapped_w);
                                has_snap_x = false;
                                matched_w_peer = other;
                            }
                        }
                    }

                    if (!has_snap_x && matched_w_peer == null && settings.snap_to_grid) {
                        double gs = (double) settings.grid_size.clamp (8, 128);
                        double grid_edge = Math.round (active_edge / gs) * gs;
                        double cand_w = east ? (grid_edge - x) : (right_edge - grid_edge);
                        if (cand_w >= MIN_ITEM_SIZE) {
                            snapped_w = cand_w;
                            snapped_x = east ? x : grid_edge;
                        }
                    }

                    x = snapped_x;
                    w = snapped_w;
                    if (matched_w_peer != null) {
                        size_guides.add (SizeGuideRect () { x = x, y = y, w = w, h = h, is_width = true });
                        size_guides.add (SizeGuideRect () {
                            x = matched_w_peer.x, y = matched_w_peer.y,
                            w = matched_w_peer.width, h = matched_w_peer.height,
                            is_width = true
                        });
                    }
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

                    // Size-matching height guide
                    CanvasItemModel? matched_h_peer = null;
                    if (slide != null) {
                        foreach (var other in slide.items) {
                            if (other == item) continue;
                            double h_diff = other.height - h;
                            if (Math.fabs (h_diff) <= SNAP_THRESHOLD && Math.fabs (h_diff) < Math.fabs (best_diff) && other.height >= MIN_ITEM_SIZE) {
                                best_diff = h_diff;
                                snapped_h = other.height;
                                snapped_y = south ? y : (bottom_edge - snapped_h);
                                has_snap_y = false;
                                matched_h_peer = other;
                            }
                        }
                    }

                    if (!has_snap_y && matched_h_peer == null && settings.snap_to_grid) {
                        double gs = (double) settings.grid_size.clamp (8, 128);
                        double grid_edge = Math.round (active_edge / gs) * gs;
                        double cand_h = south ? (grid_edge - y) : (bottom_edge - grid_edge);
                        if (cand_h >= MIN_ITEM_SIZE) {
                            snapped_h = cand_h;
                            snapped_y = south ? y : grid_edge;
                        }
                    }

                    y = snapped_y;
                    h = snapped_h;
                    if (matched_h_peer != null) {
                        size_guides.add (SizeGuideRect () { x = x, y = y, w = w, h = h, is_width = false });
                        size_guides.add (SizeGuideRect () {
                            x = matched_h_peer.x, y = matched_h_peer.y,
                            w = matched_h_peer.width, h = matched_h_peer.height,
                            is_width = false
                        });
                    }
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
                    if (other == exclude || selected_items.contains (other)) continue;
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
                    if (other == exclude || selected_items.contains (other)) continue;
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

            var slide_rect = Graphene.Rect () {
                origin = Graphene.Point () { x = (float) sx, y = (float) sy },
                size = Graphene.Size () { width = (float) sw, height = (float) sh }
            };
            var slide_rrect = Gsk.RoundedRect ().init_from_rect (slide_rect, 2.0f);

            // Soft GPU outset shadow
            snapshot.append_outset_shadow (
                slide_rrect,
                Gdk.RGBA () { red = 0.0f, green = 0.0f, blue = 0.0f, alpha = 0.35f },
                0.0f, 4.0f, 0.0f, 12.0f
            );

            if (slide != null) {
                snapshot.push_clip (slide_rect);
                GskSlidePainter.draw_slide_background (snapshot, presentation, slide, sx, sy, sw, sh);

                // Master background items behind slide items
                var master = (presentation != null) ? presentation.find_master_by_id (slide.master_id) : null;
                if (master != null && master.items.size > 0) {
                    var pango_ctx = get_pango_context ();
                    foreach (var mitem in master.items) {
                        double mx, my;
                        canvas_layout.virtual_to_widget (mitem.x, mitem.y, out mx, out my);
                        double mw = mitem.width * canvas_layout.scale;
                        double mh = mitem.height * canvas_layout.scale;
                        GskSlidePainter.draw_item_node (
                            snapshot,
                            pango_ctx,
                            mitem,
                            current_assets,
                            mx,
                            my,
                            mw,
                            mh,
                            canvas_layout.scale,
                            master_tex_cache
                        );
                    }
                }

                // Subtle grid dots when grid_enabled is active
                var settings = Belfalas.Services.Settings.get_default ();
                if (settings.grid_enabled && canvas_layout.scale > 0.001) {
                    int step = settings.grid_size.clamp (8, 128);
                    while ((double) step * canvas_layout.scale < 8.0 && step < 512) {
                        step *= 2;
                    }
                    double min_vx = canvas_layout.aspect_ratio.min_x ();
                    double max_vx = canvas_layout.aspect_ratio.max_x ();
                    double start_vx = Math.ceil (min_vx / (double) step) * (double) step;
                    var dot_rgba = Gdk.RGBA () { red = 0.72f, green = 0.76f, blue = 0.84f, alpha = 0.28f };
                    for (double vx = start_vx; vx <= max_vx; vx += (double) step) {
                        for (double vy = (double) step; vy < 1500.0; vy += (double) step) {
                            double wx, wy;
                            canvas_layout.virtual_to_widget (vx, vy, out wx, out wy);
                            snapshot.append_color (dot_rgba, Graphene.Rect () {
                                origin = Graphene.Point () { x = (float) Math.round (wx) - 0.75f, y = (float) Math.round (wy) - 0.75f },
                                size = Graphene.Size () { width = 1.5f, height = 1.5f }
                            });
                        }
                    }
                }
                snapshot.pop ();
            } else {
                snapshot.append_color (
                    Gdk.RGBA () { red = 0.22f, green = 0.24f, blue = 0.25f, alpha = 1.0f },
                    slide_rect
                );
            }

            // Children (CanvasItemWidgets)
            base.snapshot (snapshot);

            // Smart snap hairlines (#E66100)
            var guide_color = Gdk.RGBA () { red = 0.902f, green = 0.380f, blue = 0.0f, alpha = 0.95f };
            if (has_snap_x) {
                double gx, gy;
                canvas_layout.virtual_to_widget (snap_x_virtual, 0.0, out gx, out gy);
                snapshot.append_color (guide_color, Graphene.Rect () {
                    origin = Graphene.Point () { x = (float) Math.round (gx), y = (float) sy },
                    size = Graphene.Size () { width = 1.0f, height = (float) sh }
                });
            }
            if (has_snap_y) {
                double gx, gy;
                canvas_layout.virtual_to_widget (0.0, snap_y_virtual, out gx, out gy);
                snapshot.append_color (guide_color, Graphene.Rect () {
                    origin = Graphene.Point () { x = (float) sx, y = (float) Math.round (gy) },
                    size = Graphene.Size () { width = (float) sw, height = 1.0f }
                });
            }

            // Equal-spacing distribution guides (#2EC27E)
            if (spacing_guides.size > 0) {
                var dist_color = Gdk.RGBA () { red = 0.180f, green = 0.761f, blue = 0.494f, alpha = 0.95f };
                foreach (var sp in spacing_guides) {
                    if (sp == null) continue;
                    double wx1, wy1, wx2, wy2;
                    canvas_layout.virtual_to_widget (sp.x1, sp.y1, out wx1, out wy1);
                    canvas_layout.virtual_to_widget (sp.x2, sp.y2, out wx2, out wy2);
                    if (Math.fabs (wy1 - wy2) < 1.0) {
                        float left = (float) Math.fmin (wx1, wx2);
                        float len = (float) Math.fmax (1.0, Math.fabs (wx2 - wx1));
                        float y = (float) Math.round (wy1);
                        snapshot.append_color (dist_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = left, y = y },
                            size = Graphene.Size () { width = len, height = 1.5f }
                        });
                        snapshot.append_color (dist_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = left, y = y - 4.0f },
                            size = Graphene.Size () { width = 1.5f, height = 9.0f }
                        });
                        snapshot.append_color (dist_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = left + len - 1.5f, y = y - 4.0f },
                            size = Graphene.Size () { width = 1.5f, height = 9.0f }
                        });
                    } else {
                        float top = (float) Math.fmin (wy1, wy2);
                        float len = (float) Math.fmax (1.0, Math.fabs (wy2 - wy1));
                        float x = (float) Math.round (wx1);
                        snapshot.append_color (dist_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = x, y = top },
                            size = Graphene.Size () { width = 1.5f, height = len }
                        });
                        snapshot.append_color (dist_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = x - 4.0f, y = top },
                            size = Graphene.Size () { width = 9.0f, height = 1.5f }
                        });
                        snapshot.append_color (dist_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = x - 4.0f, y = top + len - 1.5f },
                            size = Graphene.Size () { width = 9.0f, height = 1.5f }
                        });
                    }
                }
            }

            // Size-matching resize guides
            if (size_guides.size > 0) {
                var size_color = Gdk.RGBA () { red = 0.208f, green = 0.518f, blue = 0.894f, alpha = 0.95f };
                foreach (var sg in size_guides) {
                    if (sg == null) continue;
                    double wx, wy;
                    canvas_layout.virtual_to_widget (sg.x, sg.y, out wx, out wy);
                    float rw = (float) (sg.w * canvas_layout.scale);
                    float rh = (float) (sg.h * canvas_layout.scale);
                    if (sg.is_width) {
                        float by = (float) wy + rh + 6.0f;
                        snapshot.append_color (size_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = (float) wx, y = by },
                            size = Graphene.Size () { width = rw, height = 1.5f }
                        });
                        snapshot.append_color (size_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = (float) wx, y = by - 3.0f },
                            size = Graphene.Size () { width = 1.5f, height = 7.0f }
                        });
                        snapshot.append_color (size_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = (float) wx + rw - 1.5f, y = by - 3.0f },
                            size = Graphene.Size () { width = 1.5f, height = 7.0f }
                        });
                    } else {
                        float rx = (float) wx + rw + 6.0f;
                        snapshot.append_color (size_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = rx, y = (float) wy },
                            size = Graphene.Size () { width = 1.5f, height = rh }
                        });
                        snapshot.append_color (size_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = rx - 3.0f, y = (float) wy },
                            size = Graphene.Size () { width = 7.0f, height = 1.5f }
                        });
                        snapshot.append_color (size_color, Graphene.Rect () {
                            origin = Graphene.Point () { x = rx - 3.0f, y = (float) wy + rh - 1.5f },
                            size = Graphene.Size () { width = 7.0f, height = 1.5f }
                        });
                    }
                }
            }

            // Rubber-band marquee selection rectangle
            if (marquee_active) {
                float mx = (float) Math.fmin (marquee_start_x, marquee_cur_x);
                float my = (float) Math.fmin (marquee_start_y, marquee_cur_y);
                float mw = (float) Math.fabs (marquee_cur_x - marquee_start_x);
                float mh = (float) Math.fabs (marquee_cur_y - marquee_start_y);
                if (mw > 2.0f || mh > 2.0f) {
                    var mrect = Graphene.Rect () {
                        origin = Graphene.Point () { x = mx, y = my },
                        size = Graphene.Size () { width = mw, height = mh }
                    };
                    var mrrect = Gsk.RoundedRect ().init_from_rect (mrect, 2.0f);
                    snapshot.append_color (
                        Gdk.RGBA () { red = 0.208f, green = 0.518f, blue = 0.894f, alpha = 0.14f },
                        mrect
                    );
                    var mborder = Gdk.RGBA () { red = 0.208f, green = 0.518f, blue = 0.894f, alpha = 0.90f };
                    snapshot.append_border (
                        mrrect,
                        { 1.5f, 1.5f, 1.5f, 1.5f },
                        { mborder, mborder, mborder, mborder }
                    );
                }
            }
        }

        public override void dispose () {
            if (settings_changed_id != 0) {
                Belfalas.Services.Settings.get_default ().disconnect (settings_changed_id);
                settings_changed_id = 0;
            }
            master_tex_cache.clear ();
            clear_item_widgets ();
            base.dispose ();
        }
    }
}
