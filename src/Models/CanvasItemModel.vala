/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public enum CanvasItemType {
        TEXT,
        SHAPE,
        IMAGE;

        public string to_string_id () {
            switch (this) {
                case TEXT: return "text";
                case SHAPE: return "shape";
                case IMAGE: return "image";
                default: return "text";
            }
        }

        public static CanvasItemType from_string_id (string? id) {
            if (id == null) return TEXT;
            switch (id.strip ().down ()) {
                case "shape":
                case "color": return SHAPE;
                case "image": return IMAGE;
                case "text":
                default: return TEXT;
            }
        }
    }

    public enum BuildAnimation {
        NONE,
        APPEAR,
        DISSOLVE,
        MOVE_IN,
        POP,
        WIPE;

        public string label () {
            switch (this) {
                case NONE: return "None";
                case APPEAR: return "Appear";
                case DISSOLVE: return "Dissolve";
                case MOVE_IN: return "Move In";
                case POP: return "Pop";
                case WIPE: return "Wipe";
                default: return "Appear";
            }
        }

        public new string to_string () {
            switch (this) {
                case NONE: return "none";
                case APPEAR: return "appear";
                case DISSOLVE: return "dissolve";
                case MOVE_IN: return "move-in";
                case POP: return "pop";
                case WIPE: return "wipe";
                default: return "appear";
            }
        }

        public static BuildAnimation from_string (string? id) {
            if (id == null) return APPEAR;
            switch (id.strip ().down ()) {
                case "none": return NONE;
                case "appear": return APPEAR;
                case "dissolve": return DISSOLVE;
                case "move-in": return MOVE_IN;
                case "pop": return POP;
                case "wipe": return WIPE;
                default: return APPEAR;
            }
        }
    }

    public class CanvasItemModel : GLib.Object {
        public string id { get; set; }
        public int build_step { get; set; default = 0; }
        public BuildAnimation build_animation { get; set; default = BuildAnimation.APPEAR; }
        public int build_duration_ms { get; set; default = 250; }
        public CanvasItemType item_type { get; set; default = CanvasItemType.TEXT; }

        public double x { get; set; default = 0.0; }
        public double y { get; set; default = 0.0; }
        public double width { get; set; default = 200.0; }
        public double height { get; set; default = 100.0; }

        // TEXT properties
        public string text { get; set; default = ""; }
        public string font_family { get; set; default = "Adwaita Sans"; }
        public int font_size { get; set; default = 24; }
        public string font_style { get; set; default = "Regular"; }
        public string color { get; set; default = "#FFFFFF"; }
        public int justification { get; set; default = 0; }
        public int vertical_align { get; set; default = 1; }

        // SHAPE properties
        public string background_color { get; set; default = "#3584E4"; }
        public int border_radius { get; set; default = 0; }

        // IMAGE properties
        public string asset_id { get; set; default = ""; }
        public ImageFitMode fit_mode { get; set; default = ImageFitMode.CONTAIN; }

        public CanvasItemModel (CanvasItemType item_type = CanvasItemType.TEXT) {
            this.id = GLib.Uuid.string_random ();
            this.item_type = item_type;
        }

        public CanvasItemModel clone_item (bool new_id = true) {
            var copy = new CanvasItemModel (this.item_type);
            if (!new_id) {
                copy.id = this.id;
            }
            copy.build_step = this.build_step;
            copy.build_animation = this.build_animation;
            copy.build_duration_ms = this.build_duration_ms;
            copy.x = this.x;
            copy.y = this.y;
            copy.width = this.width;
            copy.height = this.height;
            copy.text = this.text;
            copy.font_family = this.font_family;
            copy.font_size = this.font_size;
            copy.font_style = this.font_style;
            copy.color = this.color;
            copy.justification = this.justification;
            copy.vertical_align = this.vertical_align;
            copy.background_color = this.background_color;
            copy.border_radius = this.border_radius;
            copy.asset_id = this.asset_id;
            copy.fit_mode = this.fit_mode;
            return copy;
        }

        public CanvasItemModel clone (bool new_id = true) {
            return clone_item (new_id);
        }
    }
}
