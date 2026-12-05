/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

    public class BibEntry : GLib.Object {
        public string key { get; set; default = ""; }
        public string entry_type { get; set; default = "article"; }
        public string author { get; set; default = ""; }
        public string title { get; set; default = ""; }
        public string year { get; set; default = ""; }
        public string venue { get; set; default = ""; }
        public string doi { get; set; default = ""; }

        public string to_bibtex () {
            var sb = new StringBuilder ();
            sb.append_printf ("@%s{%s,\n", entry_type, key);
            if (author.strip () != "") sb.append_printf ("  author = {%s},\n", author);
            if (title.strip () != "") sb.append_printf ("  title = {%s},\n", title);
            if (venue.strip () != "") sb.append_printf ("  journal = {%s},\n", venue);
            if (year.strip () != "") sb.append_printf ("  year = {%s},\n", year);
            if (doi.strip () != "") sb.append_printf ("  doi = {%s},\n", doi);
            sb.append ("}\n");
            return sb.str;
        }

        public string format_citation () {
            string auth = author.strip () != "" ? author : "Unknown";
            string yr = year.strip () != "" ? year : "n.d.";
            string ttl = title.strip () != "" ? title : key;
            string ven = venue.strip () != "" ? " " + venue + "." : "";
            string doi_s = doi.strip () != "" ? " doi:" + doi : "";
            return "%s (%s). %s.%s%s".printf (auth, yr, ttl, ven, doi_s);
        }
    }

    public class Presentation : GLib.Object {
        public string schema_version { get; set; default = "1.0"; }
        public EngineKind engine { get; set; default = EngineKind.CANVAS; }
        public AspectRatio aspect_ratio { get; set; default = AspectRatio.RATIO_16_9; }
        public string theme_id { get; set; default = "obsidian-studio"; }
        public string title { get; set; default = "Untitled Presentation"; }
        public string author { get; set; default = ""; }
        public int current_slide_index { get; set; default = 0; }
        public int preview_slide_index { get; set; default = 0; }
        public bool dirty { get; set; default = false; }
        public GLib.File? save_file { get; set; default = null; }
        public string suggested_filename { get; set; default = "presentation.belfalas"; }
        public GLib.Bytes? preview_png { get; set; default = null; }

        public Gee.ArrayList<SlideModel> slides { get; owned set; }
        public Gee.ArrayList<SlideMasterModel> masters { get; private set; }
        public Gee.ArrayList<CustomLayoutModel> custom_layouts { get; private set; }
        public Gee.ArrayList<BibEntry> bibliography { get; private set; }
        public WebDeckModel? web_deck { get; set; default = null; }
        public BeamerDeckModel? beamer_deck { get; set; default = null; }
        public Belfalas.Services.AssetStore assets { get; owned set; }

        public Presentation (EngineKind engine = EngineKind.CANVAS) {
            this.engine = engine;
            this.slides = new Gee.ArrayList<SlideModel> ();
            this.masters = new Gee.ArrayList<SlideMasterModel> ();
            this.custom_layouts = new Gee.ArrayList<CustomLayoutModel> ();
            this.bibliography = new Gee.ArrayList<BibEntry> ();
            this.assets = new Belfalas.Services.AssetStore ();

            if (engine == EngineKind.WEB_MARKDOWN) {
                this.web_deck = new WebDeckModel ();
                this.web_deck.theme_id = this.theme_id;
            } else if (engine == EngineKind.LATEX_BEAMER) {
                this.beamer_deck = new BeamerDeckModel ();
                this.beamer_deck.theme_id = this.theme_id;
            }
        }

        public SlideMasterModel? find_master_by_id (string? id) {
            if (id == null || id.strip () == "") return null;
            foreach (var m in masters) {
                if (m.id == id) return m;
            }
            return null;
        }

        public CustomLayoutModel? find_layout_by_id (string? id) {
            if (id == null || id.strip () == "") return null;
            foreach (var l in custom_layouts) {
                if (l.id == id) return l;
            }
            return null;
        }
    }
}
