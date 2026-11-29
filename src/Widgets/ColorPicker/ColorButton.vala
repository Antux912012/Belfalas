/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Widgets.ColorPicker {

    public class ColorButton : Gtk.Button {
        private string _color_value = "#FFFFFF";
        public string color_value {
            get { return _color_value; }
            set {
                if (_color_value != value) {
                    _color_value = value;
                    queue_draw ();
                }
            }
        }

        public bool allow_gradient { get; construct; default = true; }

        public signal void color_changed (string new_value);

        private ColorPopover? popover = null;

        public ColorButton (bool allow_gradient = true) {
            Object (allow_gradient: allow_gradient);
        }

        construct {
            add_css_class ("belfalas-color-button");
            valign = Gtk.Align.CENTER;

            clicked.connect (() => {
                if (popover == null) {
                    popover = new ColorPopover (allow_gradient);
                    popover.set_parent (this);
                    popover.color_selected.connect ((val) => {
                        _color_value = val;
                        queue_draw ();
                        color_changed (val);
                    });
                }
                popover.set_color_value (_color_value);
                popover.popup ();
            });
        }

        public override void dispose () {
            if (popover != null) {
                popover.unparent ();
                popover = null;
            }
            base.dispose ();
        }

        public override void snapshot (Gtk.Snapshot snapshot) {
            base.snapshot (snapshot);

            float w = (float) get_width ();
            float h = (float) get_height ();
            if (w <= 10.0f || h <= 10.0f) return;

            float pad = 5.0f;
            Graphene.Rect rect = Graphene.Rect () {
                origin = Graphene.Point () { x = pad, y = pad },
                size = Graphene.Size () { width = w - pad * 2.0f, height = h - pad * 2.0f }
            };

            Gsk.RoundedRect rrect = Gsk.RoundedRect ();
            rrect.init_from_rect (rect, 4.0f);
            snapshot.push_rounded_clip (rrect);

            var grad = Gradient.parse (_color_value);
            if (grad != null && grad.stops.size >= 2) {
                double rad = (grad.angle_deg - 90.0) * Math.PI / 180.0;
                float cx = rect.origin.x + rect.size.width / 2.0f;
                float cy = rect.origin.y + rect.size.height / 2.0f;
                float dx = (float) (Math.cos (rad) * rect.size.width * 0.5);
                float dy = (float) (Math.sin (rad) * rect.size.height * 0.5);

                Graphene.Point start_pt = Graphene.Point () { x = cx - dx, y = cy - dy };
                Graphene.Point end_pt = Graphene.Point () { x = cx + dx, y = cy + dy };

                var gsk_stops = new Gsk.ColorStop[grad.stops.size];
                for (int i = 0; i < grad.stops.size; i++) {
                    Gdk.RGBA c;
                    if (!Utils.parse_rgba (grad.stops[i].color, out c)) {
                        c = { 0.5f, 0.5f, 0.5f, 1.0f };
                    }
                    gsk_stops[i] = Gsk.ColorStop () {
                        offset = (float) grad.stops[i].offset,
                        color = c
                    };
                }
                snapshot.append_linear_gradient (rect, start_pt, end_pt, gsk_stops);
            } else {
                Gdk.RGBA rgba;
                if (!Utils.parse_rgba (_color_value, out rgba)) {
                    rgba = { 0.8f, 0.8f, 0.8f, 1.0f };
                }
                snapshot.append_color (rgba, rect);
            }

            snapshot.pop ();
        }
    }
}
