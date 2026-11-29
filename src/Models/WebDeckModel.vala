/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public class WebDeckModel : GLib.Object {
        public string markdown_source { get; set; default = ""; }
        public string html_template { get; set; default = ""; }
        public string css_stylesheet { get; set; default = ""; }
        public string theme_id { get; set; default = "obsidian-studio"; }
        public Gee.HashMap<string, string> theme_overrides { get; owned set; }

        public WebDeckModel () {
            this.theme_overrides = new Gee.HashMap<string, string> ();
        }
    }
}
