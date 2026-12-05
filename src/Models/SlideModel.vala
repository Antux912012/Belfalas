/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public class SlideModel : GLib.Object {
        public string id { get; set; }
        public string background_color { get; set; default = "#383E41"; }
        public string? background_pattern { get; set; default = null; }
        public SlideTransition transition { get; set; default = SlideTransition.NONE; }
        public int transition_duration_ms { get; set; default = 350; }
        public string notes { get; set; default = ""; }
        public string master_id { get; set; default = ""; }
        public string layout_id { get; set; default = ""; }
        public Gee.ArrayList<CanvasItemModel> items { get; owned set; }

        public SlideModel () {
            this.id = GLib.Uuid.string_random ();
            this.items = new Gee.ArrayList<CanvasItemModel> ();
        }

        /**
         * Returns sorted distinct build_step values present on this slide.
         * Always includes 0 if there are items with step 0 or if the slide has no build steps.
         */
        public Gee.ArrayList<int> get_distinct_build_steps () {
            var set_steps = new Gee.TreeSet<int> ();
            set_steps.add (0);
            foreach (var item in items) {
                int step = item.build_step.clamp (0, 20);
                set_steps.add (step);
            }
            var result = new Gee.ArrayList<int> ();
            foreach (int s in set_steps) {
                result.add (s);
            }
            return result;
        }

        public SlideModel clone_slide (bool new_ids = true) {
            var copy = new SlideModel ();
            if (!new_ids) {
                copy.id = this.id;
            }
            copy.background_color = this.background_color;
            copy.background_pattern = this.background_pattern;
            copy.transition = this.transition;
            copy.transition_duration_ms = this.transition_duration_ms;
            copy.notes = this.notes;
            copy.master_id = this.master_id;
            copy.layout_id = this.layout_id;
            foreach (var item in items) {
                copy.items.add (item.clone_item (new_ids));
            }
            return copy;
        }
    }
}
