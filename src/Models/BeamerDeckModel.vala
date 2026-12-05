/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public class BeamerDeckModel : GLib.Object {
        public string tex_source { get; set; default = ""; }
        public string theme_id { get; set; default = "high-contrast-academic"; }
        public string beamer_theme { get; set; default = "default"; }
        public string color_theme { get; set; default = "default"; }
        public int font_size_pt { get; set; default = 11; }
        public Gee.HashMap<int, string> per_page_notes { get; owned set; }
        public GLib.Bytes? cached_pdf_bytes { get; set; default = null; }
        public bool trusted_for_autocompile { get; set; default = true; }
        public string bib_source { get; set; default = ""; }
        public bool handout_mode { get; set; default = false; }

        public BeamerDeckModel () {
            this.per_page_notes = new Gee.HashMap<int, string> ();
        }
    }
}
