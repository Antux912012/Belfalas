/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Engines.Beamer;
using Belfalas.Engines.Canvas;
using Belfalas.Engines.Web;

namespace Belfalas.Services {

    public class ExportService : GLib.Object {

        public static void export_canvas_pdf (
            Presentation pres,
            GLib.File dest
        ) throws GLib.Error {
            string? path = dest.get_path ();
            if (path == null) {
                throw new GLib.IOError.INVALID_ARGUMENT ("Destination must be a local file path");
            }

            double page_h = 540.0;
            double page_w = page_h * pres.aspect_ratio.to_double ();
            var surface = new Cairo.PdfSurface (path, page_w, page_h);
            var cr = new Cairo.Context (surface);

            foreach (var slide in pres.slides) {
                CanvasRenderer.render_slide (
                    cr,
                    slide,
                    pres.assets,
                    (int) Math.round (page_w),
                    (int) Math.round (page_h),
                    int.MAX,
                    pres.aspect_ratio
                );
                cr.show_page ();
            }

            surface.finish ();
            if (surface.status () != Cairo.Status.SUCCESS) {
                throw new GLib.IOError.FAILED ("Cairo PDF export error: %s", surface.status ().to_string ());
            }
        }

        public static void export_web_html (
            Presentation pres,
            GLib.File dest,
            bool allow_raw_html = false
        ) throws GLib.Error {
            string html = MarkdownRenderer.build_deck_html (pres, true, allow_raw_html);
            string base_css = """<style id="belfalas-export-layout">
html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: var(--slide-bg, #18191E); color: var(--slide-fg, #F5F6FA); font-family: var(--font-body, sans-serif); overflow: hidden; }
main.deck { width: 100vw; height: 100vh; position: relative; }
section.slide { display: none; box-sizing: border-box; width: 100%; height: 100%; padding: 6vh 7vw; flex-direction: column; justify-content: center; }
section.slide.active { display: flex; }
section.slide h1, section.slide h2, section.slide h3 { font-family: var(--font-heading, sans-serif); color: var(--slide-fg, #F5F6FA); }
section.slide a { color: var(--slide-accent, #3584E4); }
section.slide pre, section.slide code { background: var(--code-bg, #121317); border-radius: 6px; padding: 0.2em 0.4em; }
section.slide pre { padding: 1em; overflow-x: auto; }
section.slide img { max-width: 100%; max-height: 65vh; object-fit: contain; }
@media print {
  html, body, main.deck { height: auto; overflow: visible; }
  section.slide { display: flex !important; page-break-after: always; break-after: page; height: 100vh; }
}
</style>""";
            string nav_script = """<script>
(function() {
  var idx = 0;
  var slides = document.querySelectorAll('section.slide');
  function show(n) {
    if (!slides.length) return;
    idx = Math.max(0, Math.min(slides.length - 1, n));
    for (var i = 0; i < slides.length; i++) {
      slides[i].classList.toggle('active', i === idx);
    }
  }
  document.addEventListener('keydown', function(e) {
    if (e.key === 'ArrowRight' || e.key === ' ' || e.key === 'PageDown') { show(idx + 1); }
    else if (e.key === 'ArrowLeft' || e.key === 'PageUp') { show(idx - 1); }
  });
})();
</script>""";
            string full_html = html;
            int head_idx = full_html.index_of ("</head>");
            if (head_idx >= 0) {
                full_html = full_html.substring (0, head_idx)
                    + base_css + "\n</head>"
                    + full_html.substring (head_idx + 7);
            }
            int body_idx = full_html.last_index_of ("</body>");
            if (body_idx >= 0) {
                full_html = full_html.substring (0, body_idx)
                    + nav_script + "\n</body>"
                    + full_html.substring (body_idx + 7);
            }

            dest.replace_contents (
                full_html.data,
                null,
                false,
                GLib.FileCreateFlags.REPLACE_DESTINATION,
                null
            );
        }

        public static async void export_web_pdf (
            Presentation pres,
            GLib.File dest,
            Gtk.Window? parent = null
        ) throws GLib.Error {
            var preview = new WebPreviewView ();
            var web_view = preview.internal_web_view;

            GLib.Error? export_err = null;
            bool finished_load = false;
            bool resumed = false;

            ulong load_id = 0;
            ulong fail_id = 0;
            fail_id = web_view.load_failed.connect ((ev, uri, err) => {
                if (!finished_load) {
                    finished_load = true;
                    web_view.disconnect (load_id);
                    web_view.disconnect (fail_id);
                    export_err = err;
                    if (!resumed) {
                        resumed = true;
                        export_web_pdf.callback ();
                    }
                }
                return true;
            });
            load_id = web_view.load_changed.connect ((ev) => {
                if (ev == WebKit.LoadEvent.FINISHED && !finished_load) {
                    finished_load = true;
                    web_view.disconnect (load_id);
                    web_view.disconnect (fail_id);

                    var print_op = new WebKit.PrintOperation (web_view);
                    var print_settings = new Gtk.PrintSettings ();
                    print_settings.set_printer ("Print to File");
                    print_settings.set (Gtk.PRINT_SETTINGS_OUTPUT_FILE_FORMAT, "pdf");
                    print_settings.set (Gtk.PRINT_SETTINGS_OUTPUT_URI, dest.get_uri ());
                    print_settings.set_print_pages (Gtk.PrintPages.ALL);
                    print_op.set_print_settings (print_settings);

                    var page_setup = new Gtk.PageSetup ();
                    page_setup.set_orientation (Gtk.PageOrientation.LANDSCAPE);
                    double w_mm = 254.0;
                    double h_mm = w_mm / pres.aspect_ratio.to_double ();
                    var paper = new Gtk.PaperSize.custom ("belfalas-slide", "Slide", w_mm, h_mm, Gtk.Unit.MM);
                    page_setup.set_paper_size (paper);
                    page_setup.set_top_margin (0.0, Gtk.Unit.MM);
                    page_setup.set_bottom_margin (0.0, Gtk.Unit.MM);
                    page_setup.set_left_margin (0.0, Gtk.Unit.MM);
                    page_setup.set_right_margin (0.0, Gtk.Unit.MM);
                    print_op.set_page_setup (page_setup);

                    print_op.finished.connect (() => {
                        if (!resumed) {
                            resumed = true;
                            export_web_pdf.callback ();
                        }
                    });
                    print_op.failed.connect ((err) => {
                        export_err = err;
                        if (!resumed) {
                            resumed = true;
                            export_web_pdf.callback ();
                        }
                    });
                    if (FileUtils.test ("/.flatpak-info", FileTest.EXISTS) && parent != null) {
                        var resp = print_op.run_dialog (parent);
                        if (resp != WebKit.PrintOperationResponse.PRINT) {
                            export_err = new GLib.IOError.CANCELLED ("PDF export cancelled");
                            if (!resumed) {
                                resumed = true;
                                export_web_pdf.callback ();
                            }
                        }
                    } else {
                        print_op.print ();
                    }
                }
            });

            preview.load_presentation (pres, 0);
            yield;

            if (export_err != null) {
                throw export_err;
            }
        }

        public static void export_beamer_pdf (
            Presentation pres,
            GLib.File dest
        ) throws GLib.Error {
            if (pres.beamer_deck == null) {
                throw new GLib.IOError.NOT_FOUND ("No Beamer deck available.");
            }
            GLib.Bytes? pdf_bytes = pres.beamer_deck.cached_pdf_bytes;
            if (pdf_bytes == null) {
                var compiler = new BeamerCompiler ();
                var res = compiler.compile_sync (pres);
                compiler.cleanup ();
                if (!res.success || res.pdf_bytes == null) {
                    throw new GLib.IOError.FAILED (
                        res.error_summary.length > 0 ? res.error_summary : "Beamer compilation failed"
                    );
                }
                pres.beamer_deck.cached_pdf_bytes = res.pdf_bytes;
                pdf_bytes = res.pdf_bytes;
            }
            dest.replace_contents (
                pdf_bytes.get_data (),
                null,
                false,
                GLib.FileCreateFlags.REPLACE_DESTINATION,
                null
            );
        }

        public static void export_beamer_tex (
            Presentation pres,
            GLib.File dest
        ) throws GLib.Error {
            if (pres.beamer_deck == null) {
                throw new GLib.IOError.NOT_FOUND ("No Beamer deck available.");
            }
            dest.replace_contents (
                pres.beamer_deck.tex_source.data,
                null,
                false,
                GLib.FileCreateFlags.REPLACE_DESTINATION,
                null
            );

            GLib.File? parent_dir = dest.get_parent ();
            if (parent_dir != null) {
                string theme_id = (pres.beamer_deck.theme_id != null && pres.beamer_deck.theme_id.length > 0)
                    ? pres.beamer_deck.theme_id
                    : pres.theme_id;
                var theme = ThemePreset.get_by_id (theme_id);
                string theme_tex = ThemeProjector.build_beamer_theme_tex (theme);
                var theme_file = parent_dir.get_child ("belfalas-theme.tex");
                theme_file.replace_contents (
                    theme_tex.data,
                    null,
                    false,
                    GLib.FileCreateFlags.REPLACE_DESTINATION,
                    null
                );

                var all_assets = pres.assets.list_all ();
                if (all_assets.size > 0) {
                    var assets_dir = parent_dir.get_child ("assets");
                    try {
                        assets_dir.make_directory_with_parents (null);
                    } catch (GLib.IOError.EXISTS e) {
                        // Directory already exists
                    }
                    foreach (var entry in all_assets) {
                        if (!AssetStore.is_valid_filename (entry.filename)) continue;
                        var asset_file = assets_dir.get_child (entry.filename);
                        asset_file.replace_contents (
                            entry.data.get_data (),
                            null,
                            false,
                            GLib.FileCreateFlags.REPLACE_DESTINATION,
                            null
                        );
                    }
                }
            }
        }
    }
}
