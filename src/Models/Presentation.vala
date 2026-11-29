/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Models {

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
        public WebDeckModel? web_deck { get; set; default = null; }
        public BeamerDeckModel? beamer_deck { get; set; default = null; }
        public Belfalas.Services.AssetStore assets { get; owned set; }

        public Presentation (EngineKind engine = EngineKind.CANVAS) {
            this.engine = engine;
            this.slides = new Gee.ArrayList<SlideModel> ();
            this.assets = new Belfalas.Services.AssetStore ();

            if (engine == EngineKind.WEB_MARKDOWN) {
                this.web_deck = new WebDeckModel ();
                this.web_deck.theme_id = this.theme_id;
            } else if (engine == EngineKind.LATEX_BEAMER) {
                this.beamer_deck = new BeamerDeckModel ();
                this.beamer_deck.theme_id = this.theme_id;
            }
        }
    }
}
