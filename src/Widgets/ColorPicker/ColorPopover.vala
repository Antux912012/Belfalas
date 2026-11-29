/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Widgets.ColorPicker {

    public class ColorPopover : Gtk.Popover {
        public bool allow_gradient { get; construct; }

        public signal void color_selected (string css_value);

        private const string[] PALETTE = {
            // Neutrals (10)
            "#FFFFFF", "#F6F5F4", "#DEDDDA", "#C0BFBC", "#9A9996",
            "#77767B", "#5E5C64", "#3D3846", "#241F31", "#000000",
            // Blues & Slates (10)
            "#99C1F1", "#62A0EA", "#3584E4", "#1C71D8", "#1A5FB4",
            "#1E293B", "#0F172A", "#38BDF8", "#0284C7", "#0369A1",
            // Teals & Greens (10)
            "#8FF0A4", "#57E389", "#33D17A", "#2EC27E", "#26A269",
            "#1B3027", "#12211B", "#2DD4BF", "#0D9488", "#115E59",
            // Yellows & Oranges (10)
            "#F9F06B", "#F8E45C", "#F6D32D", "#F5C211", "#E5A50A",
            "#FFBE6F", "#FFA348", "#FF7800", "#E66100", "#C64600",
            // Reds & Magentas (10)
            "#F66151", "#ED333B", "#E01B24", "#C01C28", "#A51D2D",
            "#DC8ADD", "#C061CB", "#9141AC", "#813D9C", "#613583",
            // Warm Paper & Studio Tones (10)
            "#FAF6EE", "#EFE8DA", "#E6D7C3", "#C8B6A6", "#8D7B68",
            "#F7F8FA", "#EDF2F7", "#18191E", "#24262E", "#383E41"
        };

        private Gtk.ColorDialogButton solid_btn;
        private Gtk.ColorDialogButton grad_start_btn;
        private Gtk.ColorDialogButton grad_end_btn;
        private Gtk.Scale grad_angle_scale;
        private Gtk.Box gradient_box;
        private Gtk.Switch gradient_switch;
        private Gtk.Box gradient_toggle_row;

        private bool updating = false;

        public ColorPopover (bool allow_gradient = true) {
            Object (allow_gradient: allow_gradient);
        }

        construct {
            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
            root.margin_top = 10;
            root.margin_bottom = 10;
            root.margin_start = 10;
            root.margin_end = 10;

            // 60 curated swatches in a 10x6 grid
            var grid = new Gtk.Grid ();
            grid.row_spacing = 4;
            grid.column_spacing = 4;

            for (int i = 0; i < PALETTE.length; i++) {
                string hex = PALETTE[i];
                var swatch = new Gtk.Button ();
                swatch.add_css_class ("belfalas-swatch-btn");
                swatch.tooltip_text = hex;

                var preview = new Gtk.DrawingArea ();
                preview.set_content_width (20);
                preview.set_content_height (20);
                preview.set_draw_func ((area, cr, w, h) => {
                    Gdk.RGBA rgba;
                    if (Utils.parse_rgba (hex, out rgba)) {
                        Gdk.cairo_set_source_rgba (cr, rgba);
                        cr.paint ();
                    }
                });
                swatch.child = preview;
                swatch.clicked.connect (() => {
                    if (updating) return;
                    updating = true;
                    gradient_switch.active = false;
                    update_gradient_visibility ();
                    Gdk.RGBA rgba;
                    if (Utils.parse_rgba (hex, out rgba)) {
                        solid_btn.set_rgba (rgba);
                    }
                    updating = false;
                    color_selected (hex);
                    popdown ();
                });
                grid.attach (swatch, i % 10, i / 10, 1, 1);
            }
            root.append (grid);

            // Native ColorDialogButton (HSV + alpha + Wayland Portal eyedropper)
            var custom_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var custom_lbl = new Gtk.Label ("Custom Color");
            custom_lbl.hexpand = true;
            custom_lbl.xalign = 0.0f;
            custom_row.append (custom_lbl);

            var solid_dialog = new Gtk.ColorDialog ();
            solid_dialog.with_alpha = true;
            solid_dialog.title = "Select Color";
            solid_btn = new Gtk.ColorDialogButton (solid_dialog);
            solid_btn.notify["rgba"].connect (() => {
                if (updating) return;
                updating = true;
                gradient_switch.active = false;
                update_gradient_visibility ();
                updating = false;
                emit_solid_rgba (solid_btn.get_rgba ());
            });
            custom_row.append (solid_btn);
            root.append (custom_row);

            // Optional 2-stop Gradient controls
            gradient_toggle_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var grad_lbl = new Gtk.Label ("Linear Gradient");
            grad_lbl.hexpand = true;
            grad_lbl.xalign = 0.0f;
            gradient_switch = new Gtk.Switch ();
            gradient_switch.valign = Gtk.Align.CENTER;
            gradient_toggle_row.append (grad_lbl);
            gradient_toggle_row.append (gradient_switch);
            gradient_toggle_row.visible = allow_gradient;
            root.append (gradient_toggle_row);

            gradient_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            gradient_box.visible = false;

            var stops_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var start_lbl = new Gtk.Label ("Start");
            start_lbl.xalign = 0.0f;
            var start_dialog = new Gtk.ColorDialog ();
            start_dialog.with_alpha = true;
            grad_start_btn = new Gtk.ColorDialogButton (start_dialog);

            var end_lbl = new Gtk.Label ("End");
            end_lbl.xalign = 0.0f;
            end_lbl.margin_start = 8;
            var end_dialog = new Gtk.ColorDialog ();
            end_dialog.with_alpha = true;
            grad_end_btn = new Gtk.ColorDialogButton (end_dialog);

            stops_row.append (start_lbl);
            stops_row.append (grad_start_btn);
            stops_row.append (end_lbl);
            stops_row.append (grad_end_btn);
            gradient_box.append (stops_row);

            var angle_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var angle_lbl = new Gtk.Label ("Angle");
            angle_lbl.xalign = 0.0f;
            grad_angle_scale = new Gtk.Scale.with_range (Gtk.Orientation.HORIZONTAL, 0.0, 360.0, 5.0);
            grad_angle_scale.hexpand = true;
            grad_angle_scale.draw_value = true;
            grad_angle_scale.value_pos = Gtk.PositionType.RIGHT;
            grad_angle_scale.set_value (180.0);
            angle_row.append (angle_lbl);
            angle_row.append (grad_angle_scale);
            gradient_box.append (angle_row);

            root.append (gradient_box);

            gradient_switch.notify["active"].connect (() => {
                update_gradient_visibility ();
                if (!updating && gradient_switch.active) {
                    emit_gradient ();
                } else if (!updating && !gradient_switch.active) {
                    emit_solid_rgba (solid_btn.get_rgba ());
                }
            });

            grad_start_btn.notify["rgba"].connect (() => {
                if (!updating && gradient_switch.active) emit_gradient ();
            });
            grad_end_btn.notify["rgba"].connect (() => {
                if (!updating && gradient_switch.active) emit_gradient ();
            });
            grad_angle_scale.value_changed.connect (() => {
                if (!updating && gradient_switch.active) emit_gradient ();
            });

            this.child = root;
        }

        private void update_gradient_visibility () {
            gradient_box.visible = allow_gradient && gradient_switch.active;
        }

        private static string format_rgba_css (Gdk.RGBA c) {
            if (c.alpha >= 0.999f) {
                return Utils.rgba_to_hex (c);
            }
            int r = ((int) Math.round (c.red.clamp (0.0f, 1.0f) * 255.0)).clamp (0, 255);
            int g = ((int) Math.round (c.green.clamp (0.0f, 1.0f) * 255.0)).clamp (0, 255);
            int b = ((int) Math.round (c.blue.clamp (0.0f, 1.0f) * 255.0)).clamp (0, 255);
            return "rgba(%d, %d, %d, %.2f)".printf (r, g, b, c.alpha.clamp (0.0f, 1.0f));
        }

        private void emit_solid_rgba (Gdk.RGBA c) {
            color_selected (format_rgba_css (c));
        }

        private void emit_gradient () {
            var grad = new Gradient (grad_angle_scale.get_value ());
            grad.stops.add (new GradientStop (format_rgba_css (grad_start_btn.get_rgba ()), 0.0));
            grad.stops.add (new GradientStop (format_rgba_css (grad_end_btn.get_rgba ()), 1.0));
            color_selected (grad.to_css ());
        }

        public void set_color_value (string css_value) {
            updating = true;
            var grad = allow_gradient ? Gradient.parse (css_value) : null;
            if (grad != null && grad.stops.size >= 2) {
                gradient_switch.active = true;
                grad_angle_scale.set_value (grad.angle_deg);
                Gdk.RGBA c1, c2;
                if (Utils.parse_rgba (grad.stops[0].color, out c1)) {
                    grad_start_btn.set_rgba (c1);
                    solid_btn.set_rgba (c1);
                }
                if (Utils.parse_rgba (grad.stops[grad.stops.size - 1].color, out c2)) {
                    grad_end_btn.set_rgba (c2);
                }
            } else {
                gradient_switch.active = false;
                Gdk.RGBA c;
                if (Utils.parse_rgba (css_value, out c)) {
                    solid_btn.set_rgba (c);
                    grad_start_btn.set_rgba (c);
                    grad_end_btn.set_rgba (c);
                }
            }
            update_gradient_visibility ();
            updating = false;
        }
    }
}
