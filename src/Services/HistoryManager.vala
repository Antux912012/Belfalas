/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Services {

    public interface IUndoContext : GLib.Object {
        public abstract bool can_undo { get; }
        public abstract bool can_redo { get; }
        public abstract string? undo_label { get; }
        public abstract string? redo_label { get; }
        public abstract void undo ();
        public abstract void redo ();
        public signal void changed ();
    }

    public abstract class UndoableCommand : GLib.Object {
        public string label { get; construct; }

        protected UndoableCommand (string label) {
            Object (label: label);
        }

        public abstract void execute ();
        public abstract void undo ();
    }

    public class BatchCommand : UndoableCommand {
        private Gee.ArrayList<UndoableCommand> commands = new Gee.ArrayList<UndoableCommand> ();

        public BatchCommand (string label) {
            base (label);
        }

        public void add (UndoableCommand cmd) {
            commands.add (cmd);
        }

        public bool is_empty () {
            return commands.size == 0;
        }

        public override void execute () {
            foreach (var cmd in commands) {
                cmd.execute ();
            }
        }

        public override void undo () {
            for (int i = commands.size - 1; i >= 0; i--) {
                commands[i].undo ();
            }
        }
    }

    public class HistoryManager : GLib.Object, IUndoContext {
        public const int MAX_DEPTH = 100;

        private Gee.ArrayList<UndoableCommand> undo_stack = new Gee.ArrayList<UndoableCommand> ();
        private Gee.ArrayList<UndoableCommand> redo_stack = new Gee.ArrayList<UndoableCommand> ();

        public bool can_undo { get { return undo_stack.size > 0; } }
        public bool can_redo { get { return redo_stack.size > 0; } }

        public string? undo_label {
            get { return undo_stack.size > 0 ? undo_stack[undo_stack.size - 1].label : null; }
        }

        public string? redo_label {
            get { return redo_stack.size > 0 ? redo_stack[redo_stack.size - 1].label : null; }
        }

        public void push_and_execute (UndoableCommand cmd) {
            cmd.execute ();
            undo_stack.add (cmd);
            if (undo_stack.size > MAX_DEPTH) {
                undo_stack.remove_at (0);
            }
            redo_stack.clear ();
            changed ();
        }

        public void undo () {
            if (undo_stack.size == 0) return;
            var cmd = undo_stack.remove_at (undo_stack.size - 1);
            cmd.undo ();
            redo_stack.add (cmd);
            changed ();
        }

        public void redo () {
            if (redo_stack.size == 0) return;
            var cmd = redo_stack.remove_at (redo_stack.size - 1);
            cmd.execute ();
            undo_stack.add (cmd);
            changed ();
        }

        public void clear () {
            undo_stack.clear ();
            redo_stack.clear ();
            changed ();
        }
    }

    public class SlideBgCommand : UndoableCommand {
        private SlideModel slide;
        private string old_bg;
        private string new_bg;

        public SlideBgCommand (SlideModel slide, string new_bg) {
            base ("Change Slide Background");
            this.slide = slide;
            this.old_bg = slide.background_color;
            this.new_bg = new_bg;
        }

        public override void execute () {
            slide.background_color = new_bg;
        }

        public override void undo () {
            slide.background_color = old_bg;
        }
    }

    public class ItemColorCommand : UndoableCommand {
        private CanvasItemModel item;
        private string old_color;
        private string new_color;
        private bool is_bg;

        public ItemColorCommand (CanvasItemModel item, string new_color, bool is_bg = false) {
            base ("Change Item Color");
            this.item = item;
            this.is_bg = is_bg;
            this.old_color = is_bg ? item.background_color : item.color;
            this.new_color = new_color;
        }

        public override void execute () {
            if (is_bg) item.background_color = new_color;
            else item.color = new_color;
        }

        public override void undo () {
            if (is_bg) item.background_color = old_color;
            else item.color = old_color;
        }
    }

    public class ItemFontCommand : UndoableCommand {
        private CanvasItemModel item;
        private string old_family;
        private string new_family;

        public ItemFontCommand (CanvasItemModel item, string new_family) {
            base ("Change Item Font");
            this.item = item;
            this.old_family = item.font_family;
            this.new_family = new_family;
        }

        public override void execute () {
            item.font_family = new_family;
        }

        public override void undo () {
            item.font_family = old_family;
        }
    }

    public class MoveResizeCommand : UndoableCommand {
        private CanvasItemModel item;
        private double old_x;
        private double old_y;
        private double old_w;
        private double old_h;
        private double new_x;
        private double new_y;
        private double new_w;
        private double new_h;

        public MoveResizeCommand (
            CanvasItemModel item,
            double old_x, double old_y, double old_w, double old_h,
            double new_x, double new_y, double new_w, double new_h
        ) {
            base ("Move/Resize Item");
            this.item = item;
            this.old_x = old_x;
            this.old_y = old_y;
            this.old_w = old_w;
            this.old_h = old_h;
            this.new_x = new_x;
            this.new_y = new_y;
            this.new_w = Math.fmax (40.0, new_w);
            this.new_h = Math.fmax (40.0, new_h);
        }

        public override void execute () {
            item.x = new_x;
            item.y = new_y;
            item.width = new_w;
            item.height = new_h;
        }

        public override void undo () {
            item.x = old_x;
            item.y = old_y;
            item.width = old_w;
            item.height = old_h;
        }
    }

    public class AddSlideCommand : UndoableCommand {
        private Presentation pres;
        private SlideModel slide;
        private int index;

        public AddSlideCommand (Presentation pres, SlideModel slide, int index) {
            base ("Add Slide");
            this.pres = pres;
            this.slide = slide;
            this.index = index.clamp (0, pres.slides.size);
        }

        public override void execute () {
            int insert_idx = index.clamp (0, pres.slides.size);
            pres.slides.insert (insert_idx, slide);
            index = insert_idx;
        }

        public override void undo () {
            if (!pres.slides.remove (slide)) {
                if (index >= 0 && index < pres.slides.size) {
                    pres.slides.remove_at (index);
                }
            }
        }
    }

    public class RemoveSlideCommand : UndoableCommand {
        private Presentation pres;
        private SlideModel? slide;
        private int index;

        public RemoveSlideCommand (Presentation pres, int index) {
            base ("Remove Slide");
            this.pres = pres;
            if (index >= 0 && index < pres.slides.size) {
                this.index = index;
                this.slide = pres.slides[index];
            } else {
                this.index = -1;
                this.slide = null;
            }
        }

        public override void execute () {
            if (slide == null) return;
            int current_idx = pres.slides.index_of (slide);
            if (current_idx >= 0) {
                index = current_idx;
                pres.slides.remove_at (current_idx);
            } else if (index >= 0 && index < pres.slides.size) {
                slide = pres.slides[index];
                pres.slides.remove_at (index);
            }
        }

        public override void undo () {
            if (slide == null) return;
            int insert_idx = (index >= 0) ? index.clamp (0, pres.slides.size) : pres.slides.size;
            pres.slides.insert (insert_idx, slide);
        }
    }

    public class AddItemCommand : UndoableCommand {
        private SlideModel slide;
        private CanvasItemModel item;
        private int index;

        public AddItemCommand (SlideModel slide, CanvasItemModel item, int index = -1) {
            base ("Add Item");
            this.slide = slide;
            this.item = item;
            this.index = (index < 0) ? slide.items.size : index.clamp (0, slide.items.size);
        }

        public override void execute () {
            slide.items.insert (index.clamp (0, slide.items.size), item);
        }

        public override void undo () {
            slide.items.remove (item);
        }
    }

    public class RemoveItemCommand : UndoableCommand {
        private SlideModel slide;
        private CanvasItemModel item;
        private int index;

        public RemoveItemCommand (SlideModel slide, CanvasItemModel item) {
            base ("Remove Item");
            this.slide = slide;
            this.item = item;
            this.index = slide.items.index_of (item);
        }

        public override void execute () {
            slide.items.remove (item);
        }

        public override void undo () {
            int pos = (index < 0) ? slide.items.size : index.clamp (0, slide.items.size);
            slide.items.insert (pos, item);
        }
    }
}
