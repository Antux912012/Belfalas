/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Web {

    public class WebPreviewView : Gtk.Widget {
        private class ViewSlot : GLib.Object {
            private GLib.WeakRef weak_view;

            public ViewSlot (WebPreviewView view) {
                weak_view = GLib.WeakRef (view);
            }

            public WebPreviewView? get_view () {
                return (WebPreviewView?) weak_view.get ();
            }
        }

        private static WebKit.NetworkSession? shared_session = null;
        private static WebKit.WebContext? shared_context = null;
        private static Gee.HashMap<string, ViewSlot>? view_registry = null;
        private static GLib.Regex? asset_uri_regex = null;

        private WebKit.WebView? web_view = null;
        private AssetStore? local_assets = null;
        private string view_id = "";
        private int pending_slide_index = 0;
        private int pending_build_step = int.MAX;
        private bool page_loaded = false;
        private bool is_disposed = false;
        public bool show_notes_in_print { get; set; default = false; }
        private GLib.Cancellable? js_cancellable = null;
        private ulong decide_policy_id = 0;
        private ulong load_changed_id = 0;
        private ulong realize_id = 0;

        public WebKit.WebView? internal_web_view { get { return web_view; } }

        private static void ensure_shared_context () {
            if (shared_session == null) {
                shared_session = new WebKit.NetworkSession.ephemeral ();
            }
            if (shared_context == null) {
                shared_context = new WebKit.WebContext ();
                shared_context.set_cache_model (WebKit.CacheModel.DOCUMENT_VIEWER);
                shared_context.register_uri_scheme ("belfalas-asset", handle_asset_uri);
            }
            if (view_registry == null) {
                view_registry = new Gee.HashMap<string, ViewSlot> ();
            }
            if (asset_uri_regex == null) {
                try {
                    asset_uri_regex = new GLib.Regex ("^belfalas-asset://([a-zA-Z0-9_-]+)/([a-zA-Z0-9._-]+\\.[a-zA-Z0-9]{1,8})$");
                } catch (GLib.RegexError e) {
                    warning ("Asset URI regex error: %s", e.message);
                }
            }
        }

        private static void handle_asset_uri (WebKit.URISchemeRequest request) {
            string uri = request.get_uri () ?? "";
            GLib.MatchInfo? mi = null;
            if (asset_uri_regex == null || !asset_uri_regex.match (uri, 0, out mi) || mi == null) {
                request.finish_error (new GLib.IOError.INVALID_ARGUMENT ("Invalid belfalas-asset URI"));
                return;
            }

            string host = mi.fetch (1);
            string fname = mi.fetch (2);
            if (!MarkdownRenderer.is_safe_asset_filename (fname)) {
                request.finish_error (new GLib.IOError.NOT_FOUND ("Asset not found"));
                return;
            }

            if (host == "vendor" || host == "local") {
                GLib.Bytes? res_bytes = MarkdownRenderer.load_web_resource_bytes (fname);
                if (res_bytes == null) {
                    string katex_candidate = Path.build_filename ("/usr/share/javascript/katex", fname);
                    if (FileUtils.test (katex_candidate, FileTest.IS_REGULAR)) {
                        try {
                            uint8[] raw;
                            FileUtils.get_data (katex_candidate, out raw);
                            res_bytes = new GLib.Bytes (raw);
                        } catch (GLib.Error e) {}
                    }
                }
                if (res_bytes == null) {
                    request.finish_error (new GLib.IOError.NOT_FOUND ("Vendor asset not found"));
                    return;
                }
                string mime = fname.has_suffix (".js") ? "application/javascript; charset=utf-8"
                    : fname.has_suffix (".css") ? "text/css; charset=utf-8"
                    : AssetStore.guess_mime_type (fname);
                var stream = new GLib.MemoryInputStream.from_bytes (res_bytes);
                request.finish (stream, (int64) res_bytes.get_size (), mime);
                return;
            }

            if (view_registry == null) {
                request.finish_error (new GLib.IOError.NOT_FOUND ("Asset not found"));
                return;
            }

            ViewSlot? slot = view_registry.get (host);
            WebPreviewView? view = (slot != null) ? slot.get_view () : null;
            if (view == null || view.is_disposed || view.local_assets == null) {
                request.finish_error (new GLib.IOError.NOT_FOUND ("Asset not found"));
                return;
            }

            AssetEntry? entry = view.local_assets.get_by_filename (fname);
            if (entry == null) {
                request.finish_error (new GLib.IOError.NOT_FOUND ("Asset not found"));
                return;
            }

            var stream = new GLib.MemoryInputStream.from_bytes (entry.data);
            request.finish (stream, (int64) entry.data.get_size (), entry.mime_type);
        }

        construct {
            set_layout_manager (new Gtk.BinLayout ());
            hexpand = true;
            vexpand = true;

            ensure_shared_context ();
            view_id = "view-" + GLib.Uuid.string_random ().replace ("-", "").substring (0, 12);
            view_registry.set (view_id, new ViewSlot (this));
            js_cancellable = new GLib.Cancellable ();

            var settings = new WebKit.Settings ();
            // WebKitGTK 6.0 only has ALWAYS and NEVER (ON_DEMAND was removed in 6.0)
            string? disable_dmabuf = GLib.Environment.get_variable ("WEBKIT_DISABLE_DMABUF_RENDERER");
            string? gsk_renderer = GLib.Environment.get_variable ("GSK_RENDERER");
            string? libgl_sw = GLib.Environment.get_variable ("LIBGL_ALWAYS_SOFTWARE");
            bool software_render = (disable_dmabuf != null && disable_dmabuf != "" && disable_dmabuf != "0") ||
                                   (gsk_renderer != null && gsk_renderer.down () == "cairo") ||
                                   (libgl_sw == "1");
            settings.hardware_acceleration_policy = software_render
                ? WebKit.HardwareAccelerationPolicy.NEVER
                : WebKit.HardwareAccelerationPolicy.ALWAYS;
            settings.enable_javascript = true;
            settings.enable_developer_extras = false;
            settings.allow_file_access_from_file_urls = false;
            settings.allow_universal_access_from_file_urls = false;

            web_view = (WebKit.WebView) GLib.Object.new (
                typeof (WebKit.WebView),
                "network-session", shared_session,
                "web-context", shared_context,
                "settings", settings
            );
            web_view.hexpand = true;
            web_view.vexpand = true;

            // Block external navigation and new-window actions
            decide_policy_id = web_view.decide_policy.connect ((decision, decision_type) => {
                if (decision_type == WebKit.PolicyDecisionType.NAVIGATION_ACTION ||
                    decision_type == WebKit.PolicyDecisionType.NEW_WINDOW_ACTION) {
                    var nav_decision = (WebKit.NavigationPolicyDecision) decision;
                    var action = nav_decision.get_navigation_action ();
                    string? uri = action.get_request ().get_uri ();
                    if (uri != null && uri != "about:blank" && !uri.has_prefix ("belfalas-asset://")) {
                        decision.ignore ();
                        return true;
                    }
                }
                return false;
            });

            load_changed_id = web_view.load_changed.connect ((load_event) => {
                if (is_disposed) return;
                if (load_event == WebKit.LoadEvent.FINISHED) {
                    page_loaded = true;
                    apply_slide_js (pending_slide_index, pending_build_step);
                }
            });

            web_view.set_parent (this);

            realize_id = realize.connect (() => {
                if (is_disposed || web_view == null) return;
                var native = get_native ();
                if (native != null && native.get_renderer () is Gsk.CairoRenderer) {
                    web_view.get_settings ().hardware_acceleration_policy = WebKit.HardwareAccelerationPolicy.NEVER;
                }
            });
        }

        public void load_presentation (Presentation pres, int slide_index = 0, int build_step = int.MAX) {
            if (is_disposed || web_view == null) return;
            local_assets = pres.assets;
            pending_slide_index = slide_index;
            pending_build_step = build_step;
            page_loaded = false;

            string html = build_preview_html (pres);
            web_view.load_html (html, "belfalas-asset://%s/".printf (view_id));
        }

        public void show_slide (int idx, int build_step = int.MAX) {
            if (is_disposed) return;
            pending_slide_index = idx;
            pending_build_step = build_step;
            if (page_loaded) {
                apply_slide_js (idx, build_step);
            }
        }

        private void eval_js_safe (string js) {
            if (is_disposed || web_view == null) return;
            web_view.evaluate_javascript.begin (js, -1, null, null, js_cancellable, (obj, res) => {
                if (is_disposed || web_view == null) return;
                try {
                    web_view.evaluate_javascript.end (res);
                } catch (GLib.Error e) {
                    if (!(e is GLib.IOError.CANCELLED)) {
                        warning ("WebPreviewView JS error: %s", e.message);
                    }
                }
            });
        }

        public void update_theme_live (ThemePreset theme, Gee.HashMap<string, string>? overrides = null) {
            if (is_disposed || !page_loaded || web_view == null) return;

            string bg = resolve_color (overrides, "--slide-bg", theme.bg);
            string surface = resolve_color (overrides, "--slide-surface", theme.surface);
            string fg = resolve_color (overrides, "--slide-fg", theme.fg);
            string fg_muted = resolve_color (overrides, "--slide-fg-muted", theme.fg_muted);
            string accent = resolve_color (overrides, "--slide-accent", theme.accent);
            string code_bg = resolve_color (overrides, "--code-bg", theme.code_bg);
            string font_heading = resolve_font (overrides, "--font-heading", theme.font_heading);
            string font_body = resolve_font (overrides, "--font-body", theme.font_body);

            string js = """(function() {
  var r = document.documentElement.style;
  r.setProperty('--slide-bg', %s);
  r.setProperty('--slide-surface', %s);
  r.setProperty('--slide-fg', %s);
  r.setProperty('--slide-fg-muted', %s);
  r.setProperty('--slide-accent', %s);
  r.setProperty('--slide-accent-fg', %s);
  r.setProperty('--code-bg', %s);
  r.setProperty('--font-heading', %s);
  r.setProperty('--font-body', %s);
})();""".printf (
                js_quote (bg),
                js_quote (surface),
                js_quote (fg),
                js_quote (fg_muted),
                js_quote (accent),
                js_quote (theme.accent_fg),
                js_quote (code_bg),
                js_quote (font_heading),
                js_quote (font_body)
            );
            eval_js_safe (js);
        }

        private void apply_slide_js (int idx, int build_step) {
            if (is_disposed || web_view == null) return;
            int step_val = (build_step == int.MAX) ? 999999 : build_step;
            string js = """(function(idx, step) {
  window.belfalasShowSlide = function(i, s) {
    var slides = document.querySelectorAll('section.slide');
    for (var k = 0; k < slides.length; k++) {
      slides[k].classList.toggle('active', k === i);
    }
    if (slides[i]) {
      var frags = slides[i].querySelectorAll('.fragment');
      for (var j = 0; j < frags.length; j++) {
        var fs = parseInt(frags[j].getAttribute('data-step') || '0', 10);
        frags[j].classList.toggle('visible', fs <= s);
      }
    }
  };
  window.belfalasShowSlide(idx, step);
})(%d, %d);""".printf (idx, step_val);
            eval_js_safe (js);
        }

        private string build_preview_html (Presentation pres) {
            string base_html = MarkdownRenderer.build_deck_html (pres, false, false);
            base_html = base_html.replace ("belfalas-asset://deck/", "belfalas-asset://%s/".printf (view_id));
            string print_notes_css = show_notes_in_print
                ? "@media print { .notes, .belfalas-notes { display: block !important; margin-top: 1.5em; padding: 0.75em 1em; border-left: 3px solid var(--slide-accent, #3584E4); background: rgba(127, 127, 127, 0.12); font-size: 0.95rem; line-height: 1.4; white-space: pre-wrap; } }\n"
                : "";
            string base_layout_css = """<style id="belfalas-base-layout">
html, body { margin: 0; padding: 0; width: 100%%; height: 100%%; background: var(--slide-bg, #18191E); color: var(--slide-fg, #F5F6FA); font-family: var(--font-body, sans-serif); overflow: hidden; }
main.deck { width: 100vw; height: 100vh; position: relative; }
section.slide { display: none; box-sizing: border-box; width: 100%%; height: 100%%; padding: 6vh 7vw; flex-direction: column; justify-content: center; }
section.slide.active { display: flex; }
section.slide h1, section.slide h2, section.slide h3 { font-family: var(--font-heading, sans-serif); color: var(--slide-fg, #F5F6FA); margin: 0 0 0.5em 0; }
section.slide p, section.slide li { font-size: 1.4rem; line-height: 1.5; }
section.slide a { color: var(--slide-accent, #3584E4); }
section.slide pre, section.slide code { background: var(--code-bg, #121317); border-radius: 6px; padding: 0.2em 0.4em; }
section.slide pre { padding: 1em; overflow-x: auto; }
section.slide img { max-width: 100%%; max-height: 65vh; object-fit: contain; }
.fragment { opacity: 0.0; transition: opacity 150ms ease; }
.fragment.visible { opacity: 1.0; }
@media print {
  html, body, main.deck { height: auto; overflow: visible; }
  section.slide { display: flex !important; page-break-after: always; break-after: page; height: 100vh; }
  .fragment { opacity: 1.0 !important; }
}
%s</style>""".printf (print_notes_css);
            return base_html.replace ("</head>", base_layout_css + "\n</head>");
        }

        private static string resolve_color (
            Gee.HashMap<string, string>? overrides,
            string key,
            string fallback
        ) {
            if (overrides != null && overrides.has_key (key)) {
                Gdk.RGBA tmp;
                if (Utils.parse_rgba (overrides[key], out tmp)) {
                    return overrides[key].strip ();
                }
            }
            return fallback;
        }

        private static string resolve_font (
            Gee.HashMap<string, string>? overrides,
            string key,
            string fallback_family
        ) {
            if (overrides != null && overrides.has_key (key) && ThemeProjector.is_valid_css_font (overrides[key])) {
                return overrides[key].strip ();
            }
            return "\"%s\", \"Liberation Sans\", \"DejaVu Sans\", sans-serif".printf (fallback_family);
        }

        private static string js_quote (string s) {
            string escaped = s.replace ("\\", "\\\\")
                .replace ("\"", "\\\"")
                .replace ("\n", "\\n")
                .replace ("\r", "\\r")
                .replace ("\u2028", "\\u2028")
                .replace ("\u2029", "\\u2029")
                .replace ("</", "<\\/");
            return "\"" + escaped + "\"";
        }

        public override void dispose () {
            is_disposed = true;
            if (js_cancellable != null) {
                js_cancellable.cancel ();
                js_cancellable = null;
            }
            if (view_registry != null && view_id.length > 0) {
                view_registry.unset (view_id);
            }
            if (realize_id != 0) {
                this.disconnect (realize_id);
                realize_id = 0;
            }
            if (web_view != null) {
                if (decide_policy_id != 0) {
                    web_view.disconnect (decide_policy_id);
                    decide_policy_id = 0;
                }
                if (load_changed_id != 0) {
                    web_view.disconnect (load_changed_id);
                    load_changed_id = 0;
                }
                if (web_view.get_parent () == this) {
                    web_view.unparent ();
                }
                web_view = null;
            }
            local_assets = null;
            base.dispose ();
        }
    }
}
