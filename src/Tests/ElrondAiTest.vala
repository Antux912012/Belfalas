/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Services;

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/elrond/provider-presets", () => {
        var all = ElrondProvider.all ();
        assert (all.length == 11);
        assert (ElrondProvider.from_string_id ("amazon_ergo") == ElrondProvider.AMAZON_ERGO);
        foreach (var prov in all) {
            string id = prov.to_string_id ();
            assert (ElrondProvider.from_string_id (id) == prov);
            assert (prov.get_display_name ().length > 0);
            assert (prov.get_default_endpoint ().length > 0);
            assert (prov.get_default_model ().length > 0);
        }
        assert (!ElrondProvider.OLLAMA.requires_api_key ());
        assert (!ElrondProvider.LM_STUDIO.requires_api_key ());
        assert (!ElrondProvider.LLAMA_CPP.requires_api_key ());
        assert (ElrondProvider.GEMINI.requires_api_key ());
        assert (ElrondProvider.CLAUDE.requires_api_key ());
        assert (ElrondProvider.OPENAI.requires_api_key ());
        assert (ElrondProvider.GROQ.requires_api_key ());
        assert (ElrondProvider.OPENROUTER.requires_api_key ());
        assert (ElrondProvider.GITHUB_MODELS.requires_api_key ());
        assert (ElrondProvider.CUSTOM.requires_api_key ());
    });

    Test.add_func ("/elrond/config-persistence-and-permissions", () => {
        string tmp_dir = GLib.DirUtils.make_tmp ("belfalas-elrond-test-XXXXXX");
        string cfg_path = GLib.Path.build_filename (tmp_dir, "elrond-ai.ini");

        var svc1 = new ElrondAiService.with_config_path (cfg_path);
        svc1.active_provider = ElrondProvider.GROQ;
        svc1.set_provider_config (
            ElrondProvider.GROQ,
            "https://api.groq.com/openai/v1",
            "llama-3.3-70b-versatile",
            "gsk_test_secret_123"
        );

        assert (GLib.FileUtils.test (cfg_path, GLib.FileTest.IS_REGULAR));
        var gfile = GLib.File.new_for_path (cfg_path);
        try {
            var info = gfile.query_info (GLib.FileAttribute.UNIX_MODE, GLib.FileQueryInfoFlags.NONE, null);
            uint32 mode = info.get_attribute_uint32 (GLib.FileAttribute.UNIX_MODE) & 0777;
            assert (mode == 0600);
        } catch (GLib.Error e) {
            assert_not_reached ();
        }

        var svc2 = new ElrondAiService.with_config_path (cfg_path);
        assert (svc2.active_provider == ElrondProvider.GROQ);
        assert (svc2.get_model_for (ElrondProvider.GROQ) == "llama-3.3-70b-versatile");
        assert (svc2.get_api_key_for (ElrondProvider.GROQ) == "gsk_test_secret_123");

        GLib.FileUtils.unlink (cfg_path);
        GLib.DirUtils.remove (tmp_dir);
    });

    Test.add_func ("/elrond/payloads-and-parsers", () => {
        assert (ElrondAiService.normalize_endpoint ("http://localhost:11434/v1/", "/chat/completions") == "http://localhost:11434/v1/chat/completions");
        assert (ElrondAiService.build_gemini_url ("https://generativelanguage.googleapis.com/v1beta/openai/", "models/gemini-2.5-flash") == "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent");

        string oai_req = ElrondAiService.build_openai_payload ("gpt-4o", 0.3, "sys", "usr");
        assert (oai_req.contains ("\"model\""));
        assert (oai_req.contains ("\"messages\""));

        string ant_req = ElrondAiService.build_anthropic_payload ("claude-3-5-sonnet-20241022", 0.3, "sys", "usr");
        assert (ant_req.contains ("\"system\""));
        assert (ant_req.contains ("\"max_tokens\""));

        string gem_req = ElrondAiService.build_gemini_payload (0.3, "sys", "usr");
        assert (gem_req.contains ("\"systemInstruction\""));
        assert (gem_req.contains ("\"contents\""));

        assert (!ElrondAiService.is_local_url ("http://localhost.evil.com/v1"));
        assert (!ElrondAiService.is_local_url ("http://127.0.0.1.evil.com/v1"));
        assert (!ElrondAiService.is_local_url ("http://user@localhost/v1"));
        assert (ElrondAiService.is_local_url ("http://localhost:11434/v1"));
        assert (ElrondAiService.is_local_url ("http://127.0.0.1:8080/v1"));
        assert (ElrondAiService.is_local_url ("http://[::1]:8080/v1"));

        var history = new Gee.ArrayList<ElrondChatTurn> ();
        history.add (new ElrondChatTurn ("user", "First question"));
        history.add (new ElrondChatTurn ("assistant", "First answer"));

        string oai_hist = ElrondAiService.build_openai_payload ("gpt-4o", 0.3, "sys", "Follow up", history);
        assert (oai_hist.contains ("\"First question\""));
        assert (oai_hist.contains ("\"First answer\""));
        assert (oai_hist.contains ("\"Follow up\""));

        string ant_hist = ElrondAiService.build_anthropic_payload ("claude-3-5-sonnet-20241022", 0.3, "sys", "Follow up", history);
        assert (ant_hist.contains ("\"First question\""));
        assert (ant_hist.contains ("\"First answer\""));
        assert (ant_hist.contains ("\"Follow up\""));

        string gem_hist = ElrondAiService.build_gemini_payload (0.3, "sys", "Follow up", history);
        assert (gem_hist.contains ("\"First question\""));
        assert (gem_hist.contains ("\"model\""));
        assert (gem_hist.contains ("\"First answer\""));
        assert (gem_hist.contains ("\"Follow up\""));

        try {
            string oai_txt = ElrondAiService.parse_openai_response ("{\"choices\":[{\"message\":{\"content\":\"Hello OpenAI\"}}]}");
            assert (oai_txt == "Hello OpenAI");

            string ant_txt = ElrondAiService.parse_anthropic_response ("{\"content\":[{\"type\":\"text\",\"text\":\"Hello Claude\"}]}");
            assert (ant_txt == "Hello Claude");

            string gem_txt = ElrondAiService.parse_gemini_response ("{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Hello Gemini\"}]}}]}");
            assert (gem_txt == "Hello Gemini");
        } catch (GLib.Error e) {
            assert_not_reached ();
        }
    });

    Test.add_func ("/elrond/presentation-helpers-all-engines", () => {
        // 1. Canvas
        var canvas_pres = new Presentation (EngineKind.CANVAS);
        canvas_pres.title = "Quarterly Review";
        var slide = new SlideModel ();
        canvas_pres.slides.add (slide);
        var history = new HistoryManager ();

        string canvas_prompt = ElrondAiService.build_slide_draft_prompt (canvas_pres, slide, "Q4 Highlights");
        assert (canvas_prompt.contains ("Quarterly Review"));
        assert (canvas_prompt.contains ("Q4 Highlights"));

        ElrondAiService.apply_ai_response_to_presentation (canvas_pres, slide, "Q4 Results\n• Revenue +20%", history);
        assert (slide.items.size == 1);
        assert (slide.items[0].text.contains ("Revenue +20%"));
        assert (history.can_undo);
        history.undo ();
        assert (slide.items.size == 0);

        ElrondAiService.apply_ai_notes_to_presentation (canvas_pres, slide, "Mention strong Q4 growth.");
        assert (slide.notes == "Mention strong Q4 growth.");

        // 2. Web Markdown
        var web_pres = new Presentation (EngineKind.WEB_MARKDOWN);
        web_pres.web_deck.markdown_source = "# Intro";
        ElrondAiService.apply_ai_response_to_presentation (web_pres, null, "## Agenda\n\n- Topic A");
        assert (web_pres.web_deck.markdown_source.contains ("---"));
        assert (web_pres.web_deck.markdown_source.contains ("## Agenda"));

        // 3. Beamer LaTeX
        var beamer_pres = new Presentation (EngineKind.LATEX_BEAMER);
        beamer_pres.beamer_deck.tex_source = "\\documentclass{beamer}\n\\begin{document}\n\\end{document}";
        ElrondAiService.apply_ai_response_to_presentation (beamer_pres, null, "\\begin{frame}{Summary}\n\\item Done\n\\end{frame}");
        assert (beamer_pres.beamer_deck.tex_source.contains ("\\begin{frame}{Summary}"));
        assert (beamer_pres.beamer_deck.tex_source.has_suffix ("\\end{document}"));
    });

    return Test.run ();
}
