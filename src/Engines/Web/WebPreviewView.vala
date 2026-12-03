/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

namespace Belfalas.Engines.Web {

    public class WebPreviewView : Gtk.Widget {
        private static WebKit.NetworkSession? shared_session = null;
        private static WebKit.WebContext? shared_context = null;
        private static AssetStore? shared_assets = null;
        private static GLib.Regex? asset_uri_regex = null;

        private WebKit.WebView web_view;
        private AssetStore? local_assets = null;
        private int pending_slide_index = 0;
        private int pending_build_step = int.MAX;
        private bool page_loaded = false;

        public WebKit.WebView internal_web_view { get { return web_view; } }

        private static void ensure_shared_context () {
            if (shared_session == null) {
                shared_session = new WebKit.NetworkSession.ephemeral ();
            }
            if (shared_context == null) {
                shared_context = new WebKit.WebContext ();
                shared_context.set_cache_model (WebKit.CacheModel.DOCUMENT_VIEWER);
                shared_context.register_uri_scheme ("belfalas-asset", handle_asset_uri);
            }
            if (asset_uri_regex == null) {
                try {
                    asset_uri_regex = new GLib.Regex ("^belfalas-asset://deck/([a-zA-Z0-9_-]+\\.[a-zA-Z0-9]{1,8})$");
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

            string fname = mi.fetch (1);
            if (!AssetStore.is_valid_filename (fname) || shared_assets == null) {
                request.finish_error (new GLib.IOError.NOT_FOUND ("Asset not found"));
                return;
            }

            AssetEntry? entry = shared_assets.get_by_filename (fname);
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

            // Block external navigation
            web_view.decide_policy.connect ((decision, decision_type) => {
                if (decision_type == WebKit.PolicyDecisionType.NAVIGATION_ACTION) {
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

            web_view.load_changed.connect ((load_event) => {
                if (load_event == WebKit.LoadEvent.FINISHED) {
                    page_loaded = true;
                    apply_slide_js (pending_slide_index, pending_build_step);
                }
            });

            web_view.set_parent (this);

            realize.connect (() => {
                var native = get_native ();
                if (native != null && native.get_renderer () is Gsk.CairoRenderer) {
                    web_view.get_settings ().hardware_acceleration_policy = WebKit.HardwareAccelerationPolicy.NEVER;
                }
            });
        }

        public void load_presentation (Presentation pres, int slide_index = 0, int build_step = int.MAX) {
            local_assets = pres.assets;
            shared_assets = pres.assets;
            pending_slide_index = slide_index;
            pending_build_step = build_step;
            page_loaded = false;

            string html = build_preview_html (pres);
            web_view.load_html (html, "belfalas-asset://deck/");
        }

        public void show_slide (int idx, int build_step = int.MAX) {
            pending_slide_index = idx;
            pending_build_step = build_step;
            if (local_assets != null) {
                shared_assets = local_assets;
            }
            if (page_loaded) {
                apply_slide_js (idx, build_step);
            }
        }

        public void update_theme_live (ThemePreset theme, Gee.HashMap<string, string>? overrides = null) {
            if (!page_loaded) return;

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
            web_view.evaluate_javascript.begin (js, -1, null, null, null);
        }

        private void apply_slide_js (int idx, int build_step) {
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
            web_view.evaluate_javascript.begin (js, -1, null, null, null);
        }

        private static string build_preview_html (Presentation pres) {
            string base_html = MarkdownRenderer.build_deck_html (pres, false, false);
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
</style>""";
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
            return "\"" + s.replace ("\\", "\\\\").replace ("\"", "\\\"").replace ("\n", "\\n") + "\"";
        }

        public override void dispose () {
            if (shared_assets == local_assets) {
                shared_assets = null;
            }
            local_assets = null;
            if (web_view != null && web_view.get_parent () == this) {
                web_view.unparent ();
            }
            base.dispose ();
        }
    }
}
