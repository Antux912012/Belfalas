/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Engines.Canvas;
using Belfalas.Engines.Web;
using Belfalas.Engines.Beamer;
using Belfalas.Widgets;

namespace Belfalas.Services {

    public class StudioCoordinator : GLib.Object {
        private unowned Window win;
        private CanvasView? canvas_view = null;
        private WebStudioView? web_view = null;
        private BeamerStudioView? beamer_view = null;
        private ClipboardService clipboard;
        private Gtk.Box? canvas_wrapper = null;

        public StudioCoordinator (Window win) {
            this.win = win;
            this.clipboard = new ClipboardService ();

            setup_actions ();
            connect_signals ();
        }

        private CanvasView ensure_canvas_view () {
            if (canvas_view != null) return canvas_view;

            canvas_view = new CanvasView ();
            canvas_view.history = win.history;
            canvas_view.dark_stage = Settings.get_default ().canvas_dark_stage;
            canvas_view.selection_changed.connect ((item) => {
                win.set_selected_item (item);
            });
            canvas_view.slide_modified.connect (() => {
                win.mark_dirty ();
            });

            // Compact Canvas insert toolbar above CanvasView
            canvas_wrapper = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            var bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            bar.add_css_class ("toolbar");
            bar.margin_start = 12;
            bar.margin_end = 12;
            bar.margin_top = 4;
            bar.margin_bottom = 4;
            bar.halign = Gtk.Align.CENTER;

            var txt_btn = new Gtk.Button.with_label ("Insert Text");
            txt_btn.icon_name = "insert-text-symbolic";
            txt_btn.action_name = "win.insert-text";

            var shape_btn = new Gtk.Button.with_label ("Insert Shape");
            shape_btn.action_name = "win.insert-shape";

            var img_btn = new Gtk.Button.with_label ("Insert Image");
            img_btn.action_name = "win.insert-image";

            bar.append (txt_btn);
            bar.append (shape_btn);
            bar.append (img_btn);

            var key_ctrl = new Gtk.EventControllerKey ();
            key_ctrl.key_pressed.connect ((keyval, keycode, state) => {
                var focus_w = win.get_focus ();
                if (focus_w is Gtk.TextView || focus_w is Gtk.Editable) {
                    return false;
                }
                bool ctrl = (state & Gdk.ModifierType.CONTROL_MASK) != 0;
                if (keyval == Gdk.Key.Delete || keyval == Gdk.Key.BackSpace) {
                    win.activate_action ("delete-item", null);
                    return true;
                } else if (ctrl && (keyval == Gdk.Key.c || keyval == Gdk.Key.C)) {
                    win.activate_action ("copy-item", null);
                    return true;
                } else if (ctrl && (keyval == Gdk.Key.v || keyval == Gdk.Key.V)) {
                    win.activate_action ("paste-item", null);
                    return true;
                }
                return false;
            });
            canvas_view.add_controller (key_ctrl);

            canvas_wrapper.append (bar);
            canvas_wrapper.append (canvas_view);
            win.set_engine_view (EngineKind.CANVAS, canvas_wrapper);
            return canvas_view;
        }

        private WebStudioView ensure_web_view () {
            if (web_view != null) return web_view;

            web_view = new WebStudioView ();
            web_view.deck_modified.connect (() => win.mark_dirty ());
            win.set_engine_view (EngineKind.WEB_MARKDOWN, web_view);
            return web_view;
        }

        private BeamerStudioView ensure_beamer_view () {
            if (beamer_view != null) return beamer_view;

            beamer_view = new BeamerStudioView ();
            beamer_view.deck_modified.connect (() => win.mark_dirty ());
            win.set_engine_view (EngineKind.LATEX_BEAMER, beamer_view);
            return beamer_view;
        }

        private void setup_actions () {
            var insert_text = new GLib.SimpleAction ("insert-text", null);
            insert_text.activate.connect (() => insert_canvas_item (CanvasItemType.TEXT));
            win.add_action (insert_text);

            var insert_shape = new GLib.SimpleAction ("insert-shape", null);
            insert_shape.activate.connect (() => insert_canvas_item (CanvasItemType.SHAPE));
            win.add_action (insert_shape);

            var insert_image = new GLib.SimpleAction ("insert-image", null);
            insert_image.activate.connect (() => prompt_insert_image (null));
            win.add_action (insert_image);

            var del_act = new GLib.SimpleAction ("delete-item", null);
            del_act.activate.connect (() => {
                if (canvas_view != null) canvas_view.delete_selected_item ();
            });
            win.add_action (del_act);

            var copy_act = new GLib.SimpleAction ("copy-item", null);
            copy_act.activate.connect (() => {
                if (win.presentation != null && canvas_view != null && canvas_view.selected_item != null) {
                    clipboard.copy_item (canvas_view.selected_item, win.presentation.assets);
                }
            });
            win.add_action (copy_act);

            var paste_act = new GLib.SimpleAction ("paste-item", null);
            paste_act.activate.connect (() => {
                var pres = win.presentation;
                if (pres == null || pres.engine != EngineKind.CANVAS) return;
                if (pres.current_slide_index < 0 || pres.current_slide_index >= pres.slides.size) return;
                var slide = pres.slides[pres.current_slide_index];
                clipboard.paste_into_slide.begin (slide, pres.assets, win.history, (obj, res) => {
                    if (clipboard.paste_into_slide.end (res) && canvas_view != null) {
                        canvas_view.refresh ();
                    }
                });
            });
            win.add_action (paste_act);
        }

        private void connect_signals () {
            win.presentation_loaded.connect ((pres) => {
                if (pres.engine == EngineKind.CANVAS) {
                    ensure_canvas_view ().set_presentation_slide (pres, pres.current_slide_index);
                } else if (pres.engine == EngineKind.WEB_MARKDOWN) {
                    ensure_web_view ().set_presentation (pres);
                } else {
                    ensure_beamer_view ().set_presentation (pres);
                }
            });

            win.slide_selection_changed.connect ((idx) => {
                var pres = win.presentation;
                if (pres == null) return;
                if (pres.engine == EngineKind.CANVAS) {
                    if (canvas_view != null) canvas_view.set_presentation_slide (pres, idx);
                } else if (pres.engine == EngineKind.WEB_MARKDOWN) {
                    if (web_view != null) web_view.show_slide (idx);
                } else {
                    if (beamer_view != null) beamer_view.show_page (idx);
                }
            });

            win.stage_appearance_changed.connect (() => {
                if (canvas_view != null) {
                    canvas_view.dark_stage = Settings.get_default ().canvas_dark_stage;
                }
            });

            win.web_theme_update_requested.connect (() => {
                var pres = win.presentation;
                if (pres == null || pres.web_deck == null || web_view == null) return;
                var preset = ThemePreset.get_by_id (pres.web_deck.theme_id);
                web_view.update_theme_live (preset, pres.web_deck.theme_overrides);
            });

            win.beamer_compile_requested.connect (() => {
                if (beamer_view != null) {
                    beamer_view.compile_now ();
                }
            });

            win.replace_image_requested.connect ((item) => {
                prompt_insert_image (item);
            });

            win.export_requested.connect ((pres) => {
                prompt_export (pres);
            });

            win.present_requested.connect ((pres) => {
                start_presentation (pres, false);
            });

            win.present_from_beginning_requested.connect ((pres) => {
                start_presentation (pres, true);
            });
        }

        private void insert_canvas_item (CanvasItemType item_type) {
            var pres = win.presentation;
            if (pres == null || pres.engine != EngineKind.CANVAS) return;
            if (pres.current_slide_index < 0 || pres.current_slide_index >= pres.slides.size) return;

            var slide = pres.slides[pres.current_slide_index];
            var theme = ThemePreset.get_by_id (pres.theme_id);
            var item = new CanvasItemModel (item_type);
            item.x = 450.0;
            item.y = 550.0;
            item.width = 600.0;
            item.height = 240.0;

            if (item_type == CanvasItemType.TEXT) {
                item.text = "New Text";
                item.font_family = theme.font_body;
                item.font_size = 28;
                item.color = theme.fg;
            } else if (item_type == CanvasItemType.SHAPE) {
                item.background_color = theme.accent;
                item.border_radius = 12;
            }

            var cv = ensure_canvas_view ();
            win.history.push_and_execute (new AddItemCommand (slide, item));
            cv.refresh ();
            cv.select_item (item);
        }

        private void prompt_insert_image (CanvasItemModel? replace_target) {
            var pres = win.presentation;
            if (pres == null || pres.engine != EngineKind.CANVAS) return;

            var dialog = new Gtk.FileDialog ();
            dialog.title = (replace_target == null) ? "Insert Image" : "Replace Image";
            var filter = new Gtk.FileFilter ();
            filter.name = "Images (PNG, JPEG, WebP, SVG)";
            filter.add_mime_type ("image/png");
            filter.add_mime_type ("image/jpeg");
            filter.add_mime_type ("image/webp");
            filter.add_mime_type ("image/svg+xml");
            var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
            filters.append (filter);
            dialog.filters = filters;

            dialog.open.begin (win, null, (obj, res) => {
                try {
                    var file = dialog.open.end (res);
                    if (file == null) return;
                    uint8[] data;
                    file.load_contents (null, out data, null);
                    string ext = "png";
                    string name = (file.get_basename () ?? "").down ();
                    if (name.has_suffix (".jpg") || name.has_suffix (".jpeg")) ext = "jpg";
                    else if (name.has_suffix (".webp")) ext = "webp";
                    else if (name.has_suffix (".svg")) ext = "svg";

                    var asset = pres.assets.add_bytes (new GLib.Bytes (data), ext);
                    if (asset == null) {
                        win.show_toast ("Failed to import image asset");
                        return;
                    }
                    if (replace_target != null) {
                        replace_target.asset_id = asset.id;
                        win.mark_dirty ();
                        if (canvas_view != null) canvas_view.refresh ();
                    } else if (pres.current_slide_index >= 0 && pres.current_slide_index < pres.slides.size) {
                        var slide = pres.slides[pres.current_slide_index];
                        var item = new CanvasItemModel (CanvasItemType.IMAGE);
                        item.x = 450.0;
                        item.y = 400.0;
                        item.width = 600.0;
                        item.height = 450.0;
                        item.asset_id = asset.id;
                        var cv = ensure_canvas_view ();
                        win.history.push_and_execute (new AddItemCommand (slide, item));
                        cv.refresh ();
                        cv.select_item (item);
                    }
                } catch (GLib.Error e) {
                    // Cancelled or unreadable
                }
            });
        }

        private void prompt_export (Presentation pres) {
            var dialog = new Gtk.FileDialog ();
            string stem = pres.title.strip ();
            if (stem == "") stem = "presentation";

            string wf = Settings.get_default ().working_folder;
            if (wf != "") {
                dialog.initial_folder = GLib.File.new_for_uri (wf);
            }

            dialog.title = "Export Presentation";
            dialog.initial_name = (pres.engine == EngineKind.WEB_MARKDOWN) ? (stem + ".html") : (stem + ".pdf");

            var f_pdf = new Gtk.FileFilter ();
            f_pdf.name = "PDF Document (*.pdf)";
            f_pdf.add_pattern ("*.pdf");

            var f_html = new Gtk.FileFilter ();
            f_html.name = "HTML5 Presentation (*.html)";
            f_html.add_pattern ("*.html");
            f_html.add_pattern ("*.htm");

            var f_tex = new Gtk.FileFilter ();
            f_tex.name = "LaTeX Beamer Source (*.tex)";
            f_tex.add_pattern ("*.tex");

            var f_png = new Gtk.FileFilter ();
            f_png.name = "PNG Slide Images (*.png)";
            f_png.add_pattern ("*.png");

            var f_odp = new Gtk.FileFilter ();
            f_odp.name = "OpenDocument Presentation (*.odp)";
            f_odp.add_pattern ("*.odp");

            var f_pptx = new Gtk.FileFilter ();
            f_pptx.name = "PowerPoint Presentation (*.pptx)";
            f_pptx.add_pattern ("*.pptx");

            var f_ppt = new Gtk.FileFilter ();
            f_ppt.name = "PowerPoint 97-2003 (*.ppt)";
            f_ppt.add_pattern ("*.ppt");

            var f_key = new Gtk.FileFilter ();
            f_key.name = "Apple Keynote (*.key)";
            f_key.add_pattern ("*.key");

            var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
            if (pres.engine == EngineKind.WEB_MARKDOWN) {
                filters.append (f_html);
                filters.append (f_pdf);
                dialog.default_filter = f_html;
            } else if (pres.engine == EngineKind.LATEX_BEAMER) {
                filters.append (f_pdf);
                filters.append (f_tex);
                dialog.default_filter = f_pdf;
            } else {
                filters.append (f_pdf);
                filters.append (f_png);
                dialog.default_filter = f_pdf;
            }
            filters.append (f_odp);
            filters.append (f_pptx);
            filters.append (f_ppt);
            filters.append (f_key);
            dialog.filters = filters;

            dialog.save.begin (win, null, (obj, res) => {
                try {
                    var file = dialog.save.end (res);
                    if (file == null) return;
                    string base_name = file.get_basename () ?? "presentation";
                    string lower = base_name.down ();
                    var active = dialog.default_filter;

                    // Enforce extension from active_filter when user omitted a known suffix
                    bool has_known_ext = lower.has_suffix (".pdf") || lower.has_suffix (".odp") ||
                        lower.has_suffix (".pptx") || lower.has_suffix (".ppt") ||
                        lower.has_suffix (".key") || lower.has_suffix (".html") ||
                        lower.has_suffix (".htm") || lower.has_suffix (".tex") ||
                        lower.has_suffix (".png");
                    if (!has_known_ext && active != null) {
                        string ext = ".pdf";
                        if (active == f_html) ext = ".html";
                        else if (active == f_tex) ext = ".tex";
                        else if (active == f_png) ext = ".png";
                        else if (active == f_odp) ext = ".odp";
                        else if (active == f_pptx) ext = ".pptx";
                        else if (active == f_ppt) ext = ".ppt";
                        else if (active == f_key) ext = ".key";
                        var parent = file.get_parent ();
                        if (parent != null) {
                            file = parent.get_child (base_name + ext);
                            lower = (file.get_basename () ?? "").down ();
                        }
                    }

                    if (lower.has_suffix (".odp")) {
                        OfficeInteropService.export_odp (pres, file);
                        win.show_toast ("Exported OpenDocument (.odp)");
                    } else if (lower.has_suffix (".pptx")) {
                        OfficeInteropService.export_pptx (pres, file);
                        win.show_toast ("Exported PowerPoint (.pptx)");
                    } else if (lower.has_suffix (".ppt")) {
                        OfficeInteropService.export_ppt (pres, file);
                        win.show_toast ("Exported PowerPoint (.ppt)");
                    } else if (lower.has_suffix (".key")) {
                        OfficeInteropService.export_keynote (pres, file);
                        win.show_toast ("Exported Keynote (.key)");
                    } else if (lower.has_suffix (".png")) {
                        if (pres.engine != EngineKind.CANVAS) {
                            win.show_toast ("PNG slide export is only supported for Visual Canvas decks");
                            return;
                        }
                        export_canvas_pngs (pres, file);
                        win.show_toast ("Exported %d PNG slide(s)".printf (pres.slides.size));
                    } else if (lower.has_suffix (".html") || lower.has_suffix (".htm")) {
                        if (pres.engine != EngineKind.WEB_MARKDOWN) {
                            win.show_toast ("HTML5 export is only supported for Markdown & CSS decks");
                            return;
                        }
                        ExportService.export_web_html (pres, file);
                        win.show_toast ("Exported HTML5 presentation");
                    } else if (lower.has_suffix (".tex")) {
                        if (pres.engine != EngineKind.LATEX_BEAMER) {
                            win.show_toast ("LaTeX (.tex) export is only supported for LaTeX Beamer decks");
                            return;
                        }
                        ExportService.export_beamer_tex (pres, file);
                        win.show_toast ("Exported LaTeX source");
                    } else if (lower.has_suffix (".pdf")) {
                        if (pres.engine == EngineKind.CANVAS) {
                            ExportService.export_canvas_pdf (pres, file);
                            win.show_toast ("Exported PDF");
                        } else if (pres.engine == EngineKind.WEB_MARKDOWN) {
                            ExportService.export_web_pdf.begin (pres, file, win, (o, r) => {
                                try {
                                    ExportService.export_web_pdf.end (r);
                                    win.show_toast ("Exported PDF");
                                } catch (GLib.Error e) {
                                    win.show_toast ("Export failed: " + e.message);
                                }
                            });
                        } else {
                            ExportService.export_beamer_pdf (pres, file);
                            win.show_toast ("Exported PDF");
                        }
                    } else {
                        win.show_toast ("Unsupported export format");
                    }
                } catch (GLib.Error e) {
                    win.show_toast ("Export failed: " + e.message);
                }
            });
        }

        private static void export_canvas_pngs (Presentation pres, GLib.File dest) throws GLib.Error {
            string? path = dest.get_path ();
            if (path == null) {
                throw new GLib.IOError.INVALID_ARGUMENT ("Destination must be a local file path");
            }
            int h = 1080;
            int w = (int) Math.round ((double) h * pres.aspect_ratio.to_double ());
            if (pres.slides.size <= 1) {
                var slide = (pres.slides.size == 1) ? pres.slides[0] : new SlideModel ();
                var tex = CanvasRenderer.render_to_texture (slide, pres.assets, w, h, int.MAX, pres.aspect_ratio);
                tex.save_to_png (path);
                return;
            }
            string dir = Path.get_dirname (path);
            string base_name = Path.get_basename (path);
            int dot = base_name.last_index_of_char ('.');
            string stem = (dot > 0) ? base_name.substring (0, dot) : base_name;
            for (int i = 0; i < pres.slides.size; i++) {
                var tex = CanvasRenderer.render_to_texture (pres.slides[i], pres.assets, w, h, int.MAX, pres.aspect_ratio);
                string out_path = Path.build_filename (dir, "%s-%02d.png".printf (stem, i + 1));
                tex.save_to_png (out_path);
            }
        }

        private bool presenting_active = false;

        private void start_presentation (Presentation pres, bool from_beginning = false) {
            if (presenting_active) return;
            var app = win.application as Gtk.Application;
            if (app == null) return;
            presenting_active = true;

            var display = Gdk.Display.get_default ();
            GLib.ListModel? monitors = (display != null) ? display.get_monitors () : null;
            int n_monitors = (monitors != null) ? (int) monitors.get_n_items () : 0;
            int aud_mon_idx = (n_monitors > 1) ? 1 : 0;
            Gdk.Monitor? external_mon = (n_monitors > 1 && monitors != null) ? (monitors.get_item (1) as Gdk.Monitor) : null;
            Gdk.Monitor? target_mon = (n_monitors > 0 && monitors != null) ? (monitors.get_item (aud_mon_idx) as Gdk.Monitor) : null;

            int aud_w = 1920;
            int aud_h = 1080;
            int aud_scale = 1;
            if (target_mon != null) {
                var geom = target_mon.get_geometry ();
                aud_scale = target_mon.get_scale_factor ().clamp (1, 4);
                if (geom.width > 0 && geom.height > 0) {
                    aud_w = geom.width;
                    aud_h = geom.height;
                }
            }

            var audience = new AudienceWindow (app, external_mon);
            var presenter = new PresenterWindow (app);
            presenter.set_can_swap_displays (n_monitors > 1);

            int slide_idx = 0;
            int step_idx = 0;

            WebPreviewView? aud_web = null;
            BeamerPreviewView? aud_beamer = null;
            Gee.ArrayList<string>? web_slides = null;

            if (pres.engine == EngineKind.CANVAS) {
                slide_idx = from_beginning
                    ? 0
                    : pres.current_slide_index.clamp (0, int.max (0, pres.slides.size - 1));
            } else if (pres.engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                web_slides = MarkdownRenderer.split_slides (pres.web_deck.markdown_source);
                slide_idx = from_beginning
                    ? 0
                    : pres.current_slide_index.clamp (0, int.max (0, web_slides.size - 1));
                aud_web = new WebPreviewView ();
                aud_web.load_presentation (pres, slide_idx);
                audience.set_slide_widget (aud_web, SlideTransition.NONE);
            } else if (pres.engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                aud_beamer = new BeamerPreviewView ();
                aud_beamer.load_pdf_bytes (pres.beamer_deck.cached_pdf_bytes);
                slide_idx = from_beginning
                    ? 0
                    : pres.current_slide_index.clamp (0, int.max (0, aud_beamer.page_count - 1));
            }

            void render_current () {
                if (pres.engine == EngineKind.CANVAS && pres.slides.size > 0) {
                    var slide = pres.slides[slide_idx];
                    var steps = slide.get_distinct_build_steps ();
                    int max_step = (step_idx < steps.size) ? steps[step_idx] : int.MAX;
                    var tex = CanvasRenderer.render_to_texture (
                        slide,
                        pres.assets,
                        aud_w * aud_scale,
                        aud_h * aud_scale,
                        max_step,
                        pres.aspect_ratio
                    );
                    var slide_transition = slide.transition;
                    int transition_dur = slide.transition_duration_ms;
                    var build_anim = BuildAnimation.NONE;
                    int build_dur = 250;

                    if (step_idx > 0) {
                        slide_transition = SlideTransition.NONE;
                        transition_dur = 0;
                        foreach (var item in slide.items) {
                            if (item.build_step == max_step && item.build_animation != BuildAnimation.NONE) {
                                build_anim = item.build_animation;
                                build_dur = item.build_duration_ms;
                                break;
                            }
                        }
                    }

                    audience.set_slide_paintable (tex, slide_transition, transition_dur, build_anim, build_dur);

                    if (presenter != null) {
                        Gdk.Texture? next_tex = null;
                        if (step_idx + 1 < steps.size) {
                            next_tex = CanvasRenderer.render_to_texture (slide, pres.assets, 480, 270, steps[step_idx + 1], pres.aspect_ratio);
                        } else if (slide_idx + 1 < pres.slides.size) {
                            var ns = pres.slides[slide_idx + 1];
                            var nsteps = ns.get_distinct_build_steps ();
                            int nmax = (nsteps.size > 0) ? nsteps[0] : int.MAX;
                            next_tex = CanvasRenderer.render_to_texture (ns, pres.assets, 480, 270, nmax, pres.aspect_ratio);
                        }
                        presenter.set_previews (tex, next_tex);
                        presenter.set_slide_info (slide_idx, pres.slides.size, slide.notes);
                    }
                } else if (pres.engine == EngineKind.WEB_MARKDOWN && aud_web != null && web_slides != null) {
                    aud_web.show_slide (slide_idx);
                    string note = (slide_idx >= 0 && slide_idx < web_slides.size)
                        ? MarkdownRenderer.render_slide (web_slides[slide_idx], pres.assets).notes
                        : "";
                    presenter.set_previews (new Gtk.WidgetPaintable (aud_web), null);
                    presenter.set_slide_info (slide_idx, web_slides.size, note);
                } else if (pres.engine == EngineKind.LATEX_BEAMER && aud_beamer != null && aud_beamer.page_count > 0) {
                    var tex = aud_beamer.render_page_texture (slide_idx, aud_w, aud_h, aud_scale);
                    if (tex != null) audience.set_slide_paintable (tex, SlideTransition.CROSSFADE);
                    if (presenter != null) {
                        Gdk.Texture? next_tex = (slide_idx + 1 < aud_beamer.page_count)
                            ? aud_beamer.render_page_texture (slide_idx + 1, 480, 270, 1)
                            : null;
                        presenter.set_previews (tex, next_tex);
                        string note = (pres.beamer_deck != null && pres.beamer_deck.per_page_notes.has_key (slide_idx))
                            ? pres.beamer_deck.per_page_notes[slide_idx] : "";
                        presenter.set_slide_info (slide_idx, aud_beamer.page_count, note);
                    }
                }
            }

            void go_next () {
                if (pres.engine == EngineKind.CANVAS && pres.slides.size > 0) {
                    var steps = pres.slides[slide_idx].get_distinct_build_steps ();
                    if (step_idx + 1 < steps.size) {
                        step_idx++;
                        render_current ();
                        return;
                    }
                    if (slide_idx + 1 < pres.slides.size) {
                        slide_idx++;
                        step_idx = 0;
                        render_current ();
                    }
                } else if (pres.engine == EngineKind.WEB_MARKDOWN && web_slides != null) {
                    if (slide_idx + 1 < web_slides.size) {
                        slide_idx++;
                        render_current ();
                    }
                } else if (pres.engine == EngineKind.LATEX_BEAMER && aud_beamer != null) {
                    if (slide_idx + 1 < aud_beamer.page_count) {
                        slide_idx++;
                        render_current ();
                    }
                }
            }

            void go_prev () {
                if (pres.engine == EngineKind.CANVAS && pres.slides.size > 0) {
                    if (step_idx > 0) {
                        step_idx--;
                        render_current ();
                        return;
                    }
                    if (slide_idx > 0) {
                        slide_idx--;
                        var steps = pres.slides[slide_idx].get_distinct_build_steps ();
                        step_idx = int.max (0, steps.size - 1);
                        render_current ();
                    }
                } else if (slide_idx > 0) {
                    slide_idx--;
                    render_current ();
                }
            }

            void go_first () {
                slide_idx = 0;
                step_idx = 0;
                render_current ();
            }

            void go_last () {
                int total = 1;
                if (pres.engine == EngineKind.CANVAS) {
                    total = pres.slides.size;
                } else if (pres.engine == EngineKind.WEB_MARKDOWN && web_slides != null) {
                    total = web_slides.size;
                } else if (pres.engine == EngineKind.LATEX_BEAMER && aud_beamer != null) {
                    total = aud_beamer.page_count;
                }
                slide_idx = int.max (0, total - 1);
                step_idx = 0;
                render_current ();
            }

            bool closed = false;
            ulong aud_next_id = 0;
            ulong aud_prev_id = 0;
            ulong aud_first_id = 0;
            ulong aud_last_id = 0;
            ulong aud_exit_id = 0;
            ulong aud_close_id = 0;
            ulong aud_laser_id = 0;
            ulong aud_blank_id = 0;
            ulong pres_next_id = 0;
            ulong pres_prev_id = 0;
            ulong pres_jump_id = 0;
            ulong pres_black_id = 0;
            ulong pres_white_id = 0;
            ulong pres_laser_id = 0;
            ulong pres_exit_id = 0;
            ulong pres_close_id = 0;
            ulong pres_swap_id = 0;

            void stop_all () {
                if (closed) return;
                closed = true;
                presenting_active = false;

                if (win.get_visible () && win.get_surface () != null) {
                    win.select_slide (slide_idx);
                }

                if (aud_next_id != 0) audience.disconnect (aud_next_id);
                if (aud_prev_id != 0) audience.disconnect (aud_prev_id);
                if (aud_first_id != 0) audience.disconnect (aud_first_id);
                if (aud_last_id != 0) audience.disconnect (aud_last_id);
                if (aud_exit_id != 0) audience.disconnect (aud_exit_id);
                if (aud_close_id != 0) audience.disconnect (aud_close_id);
                if (aud_laser_id != 0) audience.disconnect (aud_laser_id);
                if (aud_blank_id != 0) audience.disconnect (aud_blank_id);

                if (pres_next_id != 0) presenter.disconnect (pres_next_id);
                if (pres_prev_id != 0) presenter.disconnect (pres_prev_id);
                if (pres_jump_id != 0) presenter.disconnect (pres_jump_id);
                if (pres_black_id != 0) presenter.disconnect (pres_black_id);
                if (pres_white_id != 0) presenter.disconnect (pres_white_id);
                if (pres_laser_id != 0) presenter.disconnect (pres_laser_id);
                if (pres_exit_id != 0) presenter.disconnect (pres_exit_id);
                if (pres_close_id != 0) presenter.disconnect (pres_close_id);
                if (pres_swap_id != 0) presenter.disconnect (pres_swap_id);
                presenter.close ();

                audience.close ();
                aud_web = null;
                aud_beamer = null;
            }

            aud_next_id = audience.next_requested.connect (() => go_next ());
            aud_prev_id = audience.prev_requested.connect (() => go_prev ());
            aud_first_id = audience.first_requested.connect (() => go_first ());
            aud_last_id = audience.last_requested.connect (() => go_last ());
            aud_exit_id = audience.exit_requested.connect (() => stop_all ());
            aud_close_id = audience.close_request.connect (() => { stop_all (); return false; });

            pres_next_id = presenter.next_requested.connect (() => go_next ());
            pres_prev_id = presenter.prev_requested.connect (() => go_prev ());
            pres_jump_id = presenter.jump_to_slide_requested.connect ((idx) => {
                int max_idx = 0;
                if (pres.engine == EngineKind.CANVAS) max_idx = int.max (0, pres.slides.size - 1);
                else if (pres.engine == EngineKind.WEB_MARKDOWN && web_slides != null) max_idx = int.max (0, web_slides.size - 1);
                else if (pres.engine == EngineKind.LATEX_BEAMER && aud_beamer != null) max_idx = int.max (0, aud_beamer.page_count - 1);
                slide_idx = idx.clamp (0, max_idx);
                step_idx = 0;
                render_current ();
            });
            pres_black_id = presenter.blackout_toggled.connect (() => audience.toggle_blank_mode (ScreenBlankMode.BLACKOUT));
            pres_white_id = presenter.whiteout_toggled.connect (() => audience.toggle_blank_mode (ScreenBlankMode.WHITEOUT));
            pres_laser_id = presenter.laser_moved.connect ((nx, ny, vis) => audience.set_laser_position (nx, ny, vis));
            aud_laser_id = audience.laser_toggled.connect ((act) => presenter.sync_laser_toggle (act));
            aud_blank_id = audience.blank_mode_changed.connect ((mode) => presenter.sync_blank_mode (mode));
            pres_exit_id = presenter.exit_requested.connect (() => stop_all ());
            pres_close_id = presenter.close_request.connect (() => { stop_all (); return false; });
            pres_swap_id = presenter.swap_displays_requested.connect (() => {
                if (monitors == null || n_monitors < 2) return;
                aud_mon_idx = (aud_mon_idx + 1) % n_monitors;
                var next_mon = monitors.get_item (aud_mon_idx) as Gdk.Monitor;
                if (next_mon != null) {
                    audience.fullscreen_on_monitor (next_mon);
                }
            });

            render_current ();
            audience.present ();
            presenter.present ();
        }
    }
}
