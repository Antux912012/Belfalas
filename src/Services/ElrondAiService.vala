/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Services {

    public enum ElrondProvider {
        OLLAMA,
        LM_STUDIO,
        LLAMA_CPP,
        GEMINI,
        CLAUDE,
        OPENAI,
        GROQ,
        OPENROUTER,
        GITHUB_MODELS,
        AMAZON_ERGO,
        CUSTOM;

        public static ElrondProvider[] all () {
            return {
                OLLAMA,
                LM_STUDIO,
                LLAMA_CPP,
                GEMINI,
                CLAUDE,
                OPENAI,
                GROQ,
                OPENROUTER,
                GITHUB_MODELS,
                AMAZON_ERGO,
                CUSTOM
            };
        }

        public string to_string_id () {
            switch (this) {
                case OLLAMA: return "ollama";
                case LM_STUDIO: return "lm_studio";
                case LLAMA_CPP: return "llama_cpp";
                case GEMINI: return "gemini";
                case CLAUDE: return "claude";
                case OPENAI: return "openai";
                case GROQ: return "groq";
                case OPENROUTER: return "openrouter";
                case GITHUB_MODELS: return "github_models";
                case AMAZON_ERGO: return "amazon_ergo";
                case CUSTOM: return "custom";
                default: return "ollama";
            }
        }

        public static ElrondProvider from_string_id (string? id) {
            if (id == null) return OLLAMA;
            switch (id.strip ().down ()) {
                case "ollama": return OLLAMA;
                case "lm_studio":
                case "lmstudio": return LM_STUDIO;
                case "llama_cpp":
                case "llamacpp": return LLAMA_CPP;
                case "gemini": return GEMINI;
                case "claude":
                case "anthropic": return CLAUDE;
                case "openai": return OPENAI;
                case "groq": return GROQ;
                case "openrouter": return OPENROUTER;
                case "github_models": return GITHUB_MODELS;
                case "amazon_ergo":
                case "ergo": return AMAZON_ERGO;
                case "custom": return CUSTOM;
                default: return OLLAMA;
            }
        }

        public string get_display_name () {
            switch (this) {
                case OLLAMA: return "Local (Ollama)";
                case LM_STUDIO: return "Local (LM Studio)";
                case LLAMA_CPP: return "Local (llama.cpp)";
                case GEMINI: return "Google Gemini";
                case CLAUDE: return "Anthropic Claude";
                case OPENAI: return "OpenAI";
                case GROQ: return "Groq";
                case OPENROUTER: return "OpenRouter";
                case GITHUB_MODELS: return "GitHub Models";
                case AMAZON_ERGO: return "Amazon Ergo (Open-Weight)";
                case CUSTOM: return "Custom OpenAI-Compatible";
                default: return "Local (Ollama)";
            }
        }

        public string get_default_endpoint () {
            switch (this) {
                case OLLAMA: return "http://localhost:11434/v1";
                case LM_STUDIO: return "http://localhost:1234/v1";
                case LLAMA_CPP: return "http://localhost:8080/v1";
                case GEMINI: return "https://generativelanguage.googleapis.com/v1beta";
                case CLAUDE: return "https://api.anthropic.com/v1";
                case OPENAI: return "https://api.openai.com/v1";
                case GROQ: return "https://api.groq.com/openai/v1";
                case OPENROUTER: return "https://openrouter.ai/api/v1";
                case GITHUB_MODELS: return "https://models.inference.ai.azure.com";
                case AMAZON_ERGO: return "http://127.0.0.1:8000/v1";
                case CUSTOM: return "https://api.openai.com/v1";
                default: return "http://localhost:11434/v1";
            }
        }

        public string get_default_model () {
            switch (this) {
                case OLLAMA: return "qwen2.5-coder:latest";
                case LM_STUDIO: return "default";
                case LLAMA_CPP: return "default";
                case GEMINI: return "gemini-2.5-flash";
                case CLAUDE: return "claude-3-5-sonnet-20241022";
                case OPENAI: return "gpt-4o";
                case GROQ: return "llama-3.3-70b-versatile";
                case OPENROUTER: return "meta-llama/llama-3.3-70b-instruct:free";
                case GITHUB_MODELS: return "gpt-4o-mini";
                case AMAZON_ERGO: return "Amazon-FMR/Ergo";
                case CUSTOM: return "gpt-4o";
                default: return "qwen2.5-coder:latest";
            }
        }

        public bool requires_api_key () {
            switch (this) {
                case OLLAMA:
                case LM_STUDIO:
                case LLAMA_CPP:
                case AMAZON_ERGO:
                    return false;
                default:
                    return true;
            }
        }

        public string? get_env_var_name () {
            switch (this) {
                case GEMINI: return "GEMINI_API_KEY";
                case CLAUDE: return "ANTHROPIC_API_KEY";
                case OPENAI: return "OPENAI_API_KEY";
                case GROQ: return "GROQ_API_KEY";
                case OPENROUTER: return "OPENROUTER_API_KEY";
                case GITHUB_MODELS: return "GITHUB_TOKEN";
                case AMAZON_ERGO: return "AMAZON_ERGO_API_KEY";
                case CUSTOM: return "OPENAI_API_KEY";
                default: return null;
            }
        }
    }

    public class ElrondChatTurn : GLib.Object {
        public string role { get; set; default = "user"; }
        public string content { get; set; default = ""; }

        public ElrondChatTurn (string role, string content) {
            this.role = role;
            this.content = content;
        }
    }

    public class ElrondProviderConfig : GLib.Object {
        public string endpoint { get; set; default = ""; }
        public string model { get; set; default = ""; }
        public string api_key { get; set; default = ""; }
    }

    public class ElrondAiService : GLib.Object {
        private static ElrondAiService? _instance = null;

        private Soup.Session session;
        private string config_file_path;
        private Gee.HashMap<string, ElrondProviderConfig> providers;

        private ElrondProvider _active_provider = ElrondProvider.OLLAMA;
        public ElrondProvider active_provider {
            get { return _active_provider; }
            set {
                if (_active_provider != value) {
                    _active_provider = value;
                    config_changed ();
                    save ();
                }
            }
        }

        private double _temperature = 0.3;
        public double temperature {
            get { return _temperature; }
            set {
                if (_temperature != value) {
                    _temperature = value;
                    config_changed ();
                    save ();
                }
            }
        }

        private bool _auto_quota_failover = true;
        public bool auto_quota_failover {
            get { return _auto_quota_failover; }
            set {
                if (_auto_quota_failover != value) {
                    _auto_quota_failover = value;
                    config_changed ();
                    save ();
                }
            }
        }

        public signal void config_changed ();
        public signal void deck_content_updated (Presentation pres);
        public signal void failover_triggered (ElrondProvider from_provider, ElrondProvider to_provider, string reason);

        public static ElrondAiService get_default () {
            if (_instance == null) {
                string dir = GLib.Path.build_filename (GLib.Environment.get_user_config_dir (), "belfalas");
                _instance = new ElrondAiService.with_config_path (
                    GLib.Path.build_filename (dir, "elrond-ai.ini")
                );
            }
            return _instance;
        }

        public ElrondAiService.with_config_path (string config_path) {
            this.config_file_path = config_path;
            this.providers = new Gee.HashMap<string, ElrondProviderConfig> ();
            this.session = new Soup.Session () {
                timeout = 120
            };
            init_defaults ();
            load ();
        }

        private void init_defaults () {
            foreach (var prov in ElrondProvider.all ()) {
                string id = prov.to_string_id ();
                if (!providers.has_key (id)) {
                    var cfg = new ElrondProviderConfig ();
                    cfg.endpoint = prov.get_default_endpoint ();
                    cfg.model = prov.get_default_model ();
                    cfg.api_key = "";
                    providers.set (id, cfg);
                }
            }
        }

        public ElrondProviderConfig get_config_for (ElrondProvider provider) {
            string id = provider.to_string_id ();
            if (!providers.has_key (id)) {
                var cfg = new ElrondProviderConfig ();
                cfg.endpoint = provider.get_default_endpoint ();
                cfg.model = provider.get_default_model ();
                providers.set (id, cfg);
            }
            return providers.get (id);
        }

        public string get_endpoint_for (ElrondProvider provider) {
            var cfg = get_config_for (provider);
            string ep = cfg.endpoint.strip ();
            return ep.length > 0 ? ep : provider.get_default_endpoint ();
        }

        public string get_model_for (ElrondProvider provider) {
            var cfg = get_config_for (provider);
            string m = cfg.model.strip ();
            return m.length > 0 ? m : provider.get_default_model ();
        }

        public string get_api_key_for (ElrondProvider provider) {
            var cfg = get_config_for (provider);
            if (cfg.api_key.strip ().length > 0) {
                return cfg.api_key.strip ();
            }
            string? env_var = provider.get_env_var_name ();
            if (env_var != null) {
                string? val = GLib.Environment.get_variable (env_var);
                if (val != null && val.strip ().length > 0) {
                    return val.strip ();
                }
            }
            if (provider == ElrondProvider.GEMINI) {
                string? gval = GLib.Environment.get_variable ("GOOGLE_API_KEY");
                if (gval != null && gval.strip ().length > 0) {
                    return gval.strip ();
                }
            }
            return "";
        }

        public void set_provider_config (
            ElrondProvider provider,
            string endpoint,
            string model,
            string api_key
        ) {
            var cfg = get_config_for (provider);
            cfg.endpoint = endpoint.strip ();
            cfg.model = model.strip ();
            cfg.api_key = api_key.strip ();
            config_changed ();
            save ();
        }

        public void load () {
            if (!GLib.FileUtils.test (config_file_path, GLib.FileTest.EXISTS)) {
                return;
            }
            var kf = new GLib.KeyFile ();
            try {
                kf.load_from_file (config_file_path, GLib.KeyFileFlags.NONE);
                if (kf.has_group ("general")) {
                    if (kf.has_key ("general", "active_provider")) {
                        _active_provider = ElrondProvider.from_string_id (
                            kf.get_string ("general", "active_provider")
                        );
                    }
                    if (kf.has_key ("general", "temperature")) {
                        _temperature = kf.get_double ("general", "temperature");
                    }
                    if (kf.has_key ("general", "auto_quota_failover")) {
                        _auto_quota_failover = kf.get_boolean ("general", "auto_quota_failover");
                    }
                }
                foreach (var prov in ElrondProvider.all ()) {
                    string group = "provider:" + prov.to_string_id ();
                    if (!kf.has_group (group)) continue;
                    var cfg = get_config_for (prov);
                    if (kf.has_key (group, "endpoint")) {
                        cfg.endpoint = kf.get_string (group, "endpoint");
                    }
                    if (kf.has_key (group, "model")) {
                        cfg.model = kf.get_string (group, "model");
                    }
                    if (kf.has_key (group, "api_key")) {
                        cfg.api_key = kf.get_string (group, "api_key");
                    }
                }
            } catch (GLib.Error e) {
                GLib.warning ("Failed to load Elrond AI config: %s", e.message);
            }
        }

        public void save () {
            var kf = new GLib.KeyFile ();
            kf.set_string ("general", "active_provider", _active_provider.to_string_id ());
            kf.set_double ("general", "temperature", _temperature);
            kf.set_boolean ("general", "auto_quota_failover", _auto_quota_failover);

            foreach (var prov in ElrondProvider.all ()) {
                var cfg = get_config_for (prov);
                string group = "provider:" + prov.to_string_id ();
                kf.set_string (group, "endpoint", cfg.endpoint);
                kf.set_string (group, "model", cfg.model);
                kf.set_string (group, "api_key", cfg.api_key);
            }

            try {
                string parent_dir = GLib.Path.get_dirname (config_file_path);
                GLib.DirUtils.create_with_parents (parent_dir, 0700);
                string data_str = kf.to_data ();
                var gfile = GLib.File.new_for_path (config_file_path);
                gfile.replace_contents (
                    data_str.data,
                    null,
                    false,
                    GLib.FileCreateFlags.PRIVATE | GLib.FileCreateFlags.REPLACE_DESTINATION,
                    null
                );
                gfile.set_attribute_uint32 (
                    GLib.FileAttribute.UNIX_MODE,
                    0600,
                    GLib.FileQueryInfoFlags.NONE,
                    null
                );
            } catch (GLib.Error e) {
                GLib.warning ("Failed to save Elrond AI config: %s", e.message);
            }
        }

        public static bool is_local_url (string url) {
            string trimmed = url.strip ();
            if (trimmed.length == 0) return false;
            try {
                var uri = GLib.Uri.parse (trimmed, GLib.UriFlags.NONE);
                string? scheme = uri.get_scheme ();
                string? host = uri.get_host ();
                string? userinfo = uri.get_userinfo ();
                if (scheme == null || host == null) return false;
                if (userinfo != null && userinfo.length > 0) return false;
                string s = scheme.down ();
                if (s != "http" && s != "https") return false;
                string h = host.down ();
                return h == "localhost" || h == "127.0.0.1" || h == "::1" || h == "[::1]";
            } catch (GLib.UriError e) {
                return false;
            }
        }

        public static string normalize_endpoint (string base_url, string path) {
            string clean = base_url.strip ();
            while (clean.has_suffix ("/")) {
                clean = clean.substring (0, clean.length - 1);
            }
            if (clean.has_suffix (path)) {
                return clean;
            }
            return clean + path;
        }

        public static string build_gemini_url (string base_url, string model) {
            string clean = base_url.strip ();
            while (clean.has_suffix ("/")) {
                clean = clean.substring (0, clean.length - 1);
            }
            if (clean.has_suffix ("/openai")) {
                clean = clean.substring (0, clean.length - "/openai".length);
            }
            string clean_model = model.strip ();
            if (clean_model.has_prefix ("models/")) {
                clean_model = clean_model.substring ("models/".length);
            }
            return "%s/models/%s:generateContent".printf (clean, clean_model);
        }

        public static ElrondProvider[] get_free_tier_failover_order () {
            return {
                ElrondProvider.GROQ,
                ElrondProvider.GEMINI,
                ElrondProvider.OPENROUTER,
                ElrondProvider.GITHUB_MODELS
            };
        }

        public static bool is_quota_or_rate_limit (uint status_code, string response_str) {
            if (status_code == 429) {
                return true;
            }
            if (status_code == 402 || status_code == 403) {
                string lower = response_str.down ();
                return lower.contains ("quota") ||
                    lower.contains ("rate limit") ||
                    lower.contains ("rate_limit") ||
                    lower.contains ("exceeded");
            }
            return false;
        }

        public async string chat_completion_async (
            string system_prompt,
            string user_prompt,
            GLib.Cancellable? cancellable = null
        ) throws GLib.Error {
            return yield chat_completion_with_history_async (system_prompt, user_prompt, null, cancellable);
        }

        public async string chat_completion_with_history_async (
            string system_prompt,
            string user_prompt,
            Gee.ArrayList<ElrondChatTurn>? history = null,
            GLib.Cancellable? cancellable = null
        ) throws GLib.Error {
            var primary = active_provider;
            bool hit_quota = false;
            try {
                return yield execute_provider_completion_async (
                    primary, system_prompt, user_prompt, history, cancellable, out hit_quota
                );
            } catch (GLib.Error primary_err) {
                if (!hit_quota || !_auto_quota_failover) {
                    throw primary_err;
                }

                GLib.Error last_err = primary_err;
                foreach (var fallback in get_free_tier_failover_order ()) {
                    if (fallback == primary) {
                        continue;
                    }
                    if (get_api_key_for (fallback).length == 0) {
                        continue;
                    }
                    bool fallback_quota = false;
                    try {
                        string res = yield execute_provider_completion_async (
                            fallback, system_prompt, user_prompt, history, cancellable, out fallback_quota
                        );
                        failover_triggered (primary, fallback, primary_err.message);
                        return res;
                    } catch (GLib.Error fb_err) {
                        last_err = fb_err;
                        if (!fallback_quota) {
                            break;
                        }
                    }
                }
                throw last_err;
            }
        }

        private async string execute_provider_completion_async (
            ElrondProvider provider,
            string system_prompt,
            string user_prompt,
            Gee.ArrayList<ElrondChatTurn>? history,
            GLib.Cancellable? cancellable,
            out bool hit_quota
        ) throws GLib.Error {
            hit_quota = false;
            string endpoint = get_endpoint_for (provider);
            string model = get_model_for (provider);
            string key = get_api_key_for (provider);

            if (!is_local_url (endpoint) && !endpoint.down ().has_prefix ("https://")) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    "Refusing to send credentials over unencrypted HTTP to non-local endpoint '%s'. Use https://.".printf (endpoint)
                );
            }

            if (provider.requires_api_key () && key.length == 0) {
                string env_hint = provider.get_env_var_name () ?? "API key";
                throw new GLib.IOError.NOT_INITIALIZED (
                    "No API key configured for %s. Add your key in Preferences → Elrond AI or set %s.".printf (
                        provider.get_display_name (),
                        env_hint
                    )
                );
            }

            string target_url;
            string json_payload;
            if (provider == ElrondProvider.CLAUDE) {
                target_url = normalize_endpoint (endpoint, "/messages");
                json_payload = build_anthropic_payload (model, _temperature, system_prompt, user_prompt, history);
            } else if (provider == ElrondProvider.GEMINI) {
                target_url = build_gemini_url (endpoint, model);
                json_payload = build_gemini_payload (_temperature, system_prompt, user_prompt, history);
            } else {
                target_url = normalize_endpoint (endpoint, "/chat/completions");
                json_payload = build_openai_payload (model, _temperature, system_prompt, user_prompt, history);
            }

            var msg = new Soup.Message ("POST", target_url);
            msg.set_request_body_from_bytes ("application/json", new GLib.Bytes (json_payload.data));

            if (provider == ElrondProvider.CLAUDE) {
                msg.request_headers.append ("x-api-key", key);
                msg.request_headers.append ("anthropic-version", "2023-06-01");
            } else if (provider == ElrondProvider.GEMINI) {
                msg.request_headers.append ("x-goog-api-key", key);
            } else if (key.length > 0) {
                msg.request_headers.append ("Authorization", "Bearer " + key);
            }

            var bytes = yield session.send_and_read_async (msg, GLib.Priority.DEFAULT, cancellable);
            if (bytes == null) {
                throw new GLib.IOError.FAILED ("No response received from %s.".printf (provider.get_display_name ()));
            }

            unowned uint8[] raw = bytes.get_data ();
            string response_str = ((string) raw).make_valid ((ssize_t) raw.length);

            if (msg.status_code < 200 || msg.status_code >= 300) {
                hit_quota = is_quota_or_rate_limit (msg.status_code, response_str);
                throw new GLib.IOError.FAILED (
                    parse_error_response (response_str, msg.status_code, msg.reason_phrase, provider)
                );
            }

            if (provider == ElrondProvider.CLAUDE) {
                return parse_anthropic_response (response_str);
            } else if (provider == ElrondProvider.GEMINI) {
                return parse_gemini_response (response_str);
            }
            return parse_openai_response (response_str);
        }

        private static void append_chat_message_nodes (
            Json.Builder builder,
            Gee.ArrayList<ElrondChatTurn>? history
        ) {
            if (history == null) return;
            foreach (var turn in history) {
                if (turn.content.strip ().length == 0) continue;
                string role = (turn.role == "assistant") ? "assistant" : "user";
                builder.begin_object ();
                builder.set_member_name ("role");
                builder.add_string_value (role);
                builder.set_member_name ("content");
                builder.add_string_value (turn.content);
                builder.end_object ();
            }
        }

        public static string build_openai_payload (
            string model,
            double temperature,
            string system_prompt,
            string user_prompt,
            Gee.ArrayList<ElrondChatTurn>? history = null
        ) {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("model");
            builder.add_string_value (model);
            builder.set_member_name ("temperature");
            builder.add_double_value (temperature);
            builder.set_member_name ("messages");
            builder.begin_array ();

            if (system_prompt.strip ().length > 0) {
                builder.begin_object ();
                builder.set_member_name ("role");
                builder.add_string_value ("system");
                builder.set_member_name ("content");
                builder.add_string_value (system_prompt);
                builder.end_object ();
            }

            append_chat_message_nodes (builder, history);

            builder.begin_object ();
            builder.set_member_name ("role");
            builder.add_string_value ("user");
            builder.set_member_name ("content");
            builder.add_string_value (user_prompt);
            builder.end_object ();

            builder.end_array ();
            builder.end_object ();

            var gen = new Json.Generator ();
            gen.set_root (builder.get_root ());
            return gen.to_data (null);
        }

        public static string build_anthropic_payload (
            string model,
            double temperature,
            string system_prompt,
            string user_prompt,
            Gee.ArrayList<ElrondChatTurn>? history = null
        ) {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("model");
            builder.add_string_value (model);
            builder.set_member_name ("max_tokens");
            builder.add_int_value (4096);
            builder.set_member_name ("temperature");
            builder.add_double_value (temperature);

            if (system_prompt.strip ().length > 0) {
                builder.set_member_name ("system");
                builder.add_string_value (system_prompt);
            }

            builder.set_member_name ("messages");
            builder.begin_array ();
            append_chat_message_nodes (builder, history);
            builder.begin_object ();
            builder.set_member_name ("role");
            builder.add_string_value ("user");
            builder.set_member_name ("content");
            builder.add_string_value (user_prompt);
            builder.end_object ();
            builder.end_array ();
            builder.end_object ();

            var gen = new Json.Generator ();
            gen.set_root (builder.get_root ());
            return gen.to_data (null);
        }

        public static string build_gemini_payload (
            double temperature,
            string system_prompt,
            string user_prompt,
            Gee.ArrayList<ElrondChatTurn>? history = null
        ) {
            var builder = new Json.Builder ();
            builder.begin_object ();

            if (system_prompt.strip ().length > 0) {
                builder.set_member_name ("systemInstruction");
                builder.begin_object ();
                builder.set_member_name ("parts");
                builder.begin_array ();
                builder.begin_object ();
                builder.set_member_name ("text");
                builder.add_string_value (system_prompt);
                builder.end_object ();
                builder.end_array ();
                builder.end_object ();
            }

            builder.set_member_name ("contents");
            builder.begin_array ();
            if (history != null) {
                foreach (var turn in history) {
                    if (turn.content.strip ().length == 0) continue;
                    string role = (turn.role == "assistant") ? "model" : "user";
                    builder.begin_object ();
                    builder.set_member_name ("role");
                    builder.add_string_value (role);
                    builder.set_member_name ("parts");
                    builder.begin_array ();
                    builder.begin_object ();
                    builder.set_member_name ("text");
                    builder.add_string_value (turn.content);
                    builder.end_object ();
                    builder.end_array ();
                    builder.end_object ();
                }
            }
            builder.begin_object ();
            builder.set_member_name ("role");
            builder.add_string_value ("user");
            builder.set_member_name ("parts");
            builder.begin_array ();
            builder.begin_object ();
            builder.set_member_name ("text");
            builder.add_string_value (user_prompt);
            builder.end_object ();
            builder.end_array ();
            builder.end_object ();
            builder.end_array ();

            builder.set_member_name ("generationConfig");
            builder.begin_object ();
            builder.set_member_name ("temperature");
            builder.add_double_value (temperature);
            builder.end_object ();

            builder.end_object ();

            var gen = new Json.Generator ();
            gen.set_root (builder.get_root ());
            return gen.to_data (null);
        }

        private static string? safe_get_string_member (Json.Object obj, string member) {
            if (!obj.has_member (member) || obj.get_null_member (member)) return null;
            var node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) return null;
            return node.get_string ();
        }

        private static Json.Object? safe_get_object_member (Json.Object obj, string member) {
            if (!obj.has_member (member) || obj.get_null_member (member)) return null;
            var node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) return null;
            return node.get_object ();
        }

        private static Json.Array? safe_get_array_member (Json.Object obj, string member) {
            if (!obj.has_member (member) || obj.get_null_member (member)) return null;
            var node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.ARRAY) return null;
            return node.get_array ();
        }

        private static string extract_error_node (Json.Object obj) {
            var err_obj = safe_get_object_member (obj, "error");
            if (err_obj != null) {
                return extract_error_message (err_obj);
            }
            string? err_str = safe_get_string_member (obj, "error");
            if (err_str != null && err_str.strip ().length > 0) {
                return err_str.strip ();
            }
            string? msg_str = safe_get_string_member (obj, "message");
            if (msg_str != null && msg_str.strip ().length > 0) {
                return msg_str.strip ();
            }
            return "Unknown API error";
        }

        public static string parse_openai_response (string response_str) throws GLib.Error {
            var parser = new Json.Parser ();
            parser.load_from_data (response_str, -1);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                throw new GLib.IOError.INVALID_DATA ("OpenAI response is not a JSON object.");
            }
            var obj = root.get_object ();
            var choices = safe_get_array_member (obj, "choices");
            if (choices == null) {
                if (obj.has_member ("error") && !obj.get_null_member ("error")) {
                    throw new GLib.IOError.FAILED (extract_error_node (obj));
                }
                throw new GLib.IOError.INVALID_DATA ("No 'choices' array in OpenAI response.");
            }
            if (choices.get_length () == 0) return "";
            var first_node = choices.get_element (0);
            if (first_node == null || first_node.get_node_type () != Json.NodeType.OBJECT) {
                throw new GLib.IOError.INVALID_DATA ("Invalid choice entry in OpenAI response.");
            }
            var first = first_node.get_object ();
            var msg_obj = safe_get_object_member (first, "message");
            if (msg_obj != null) {
                return safe_get_string_member (msg_obj, "content") ?? "";
            }
            return safe_get_string_member (first, "text") ?? "";
        }

        public static string parse_anthropic_response (string response_str) throws GLib.Error {
            var parser = new Json.Parser ();
            parser.load_from_data (response_str, -1);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                throw new GLib.IOError.INVALID_DATA ("Anthropic response is not a JSON object.");
            }
            var obj = root.get_object ();
            var content = safe_get_array_member (obj, "content");
            if (content == null) {
                if (obj.has_member ("error") && !obj.get_null_member ("error")) {
                    throw new GLib.IOError.FAILED (extract_error_node (obj));
                }
                throw new GLib.IOError.INVALID_DATA ("No 'content' array in Anthropic response.");
            }
            var sb = new GLib.StringBuilder ();
            for (uint i = 0; i < content.get_length (); i++) {
                var elem = content.get_element (i);
                if (elem == null || elem.get_node_type () != Json.NodeType.OBJECT) continue;
                var block = elem.get_object ();
                string t = safe_get_string_member (block, "type") ?? "";
                if (t == "text") {
                    string? txt = safe_get_string_member (block, "text");
                    if (txt != null) sb.append (txt);
                }
            }
            return sb.str;
        }

        public static string parse_gemini_response (string response_str) throws GLib.Error {
            var parser = new Json.Parser ();
            parser.load_from_data (response_str, -1);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                throw new GLib.IOError.INVALID_DATA ("Gemini response is not a JSON object.");
            }
            var obj = root.get_object ();
            var candidates = safe_get_array_member (obj, "candidates");
            if (candidates == null) {
                if (obj.has_member ("error") && !obj.get_null_member ("error")) {
                    throw new GLib.IOError.FAILED (extract_error_node (obj));
                }
                throw new GLib.IOError.INVALID_DATA ("No 'candidates' array in Gemini response.");
            }
            if (candidates.get_length () == 0) return "";
            var first_node = candidates.get_element (0);
            if (first_node == null || first_node.get_node_type () != Json.NodeType.OBJECT) return "";
            var first = first_node.get_object ();
            var content = safe_get_object_member (first, "content");
            if (content == null) return "";
            var parts = safe_get_array_member (content, "parts");
            if (parts == null) return "";
            var sb = new GLib.StringBuilder ();
            for (uint i = 0; i < parts.get_length (); i++) {
                var elem = parts.get_element (i);
                if (elem == null || elem.get_node_type () != Json.NodeType.OBJECT) continue;
                var part = elem.get_object ();
                string? txt = safe_get_string_member (part, "text");
                if (txt != null) sb.append (txt);
            }
            return sb.str;
        }

        private static string extract_error_message (Json.Object err_obj) {
            string? msg = safe_get_string_member (err_obj, "message");
            if (msg != null && msg.strip ().length > 0) {
                return msg.strip ();
            }
            return "Unknown API error";
        }

        private static string sanitize_plain_error_body (string body) {
            string s = body.strip ();
            if (s.length == 0) return "";
            try {
                var tag_re = new GLib.Regex ("<[^>]+>");
                s = tag_re.replace (s, -1, 0, " ");
                var ws_re = new GLib.Regex ("\\s+");
                s = ws_re.replace (s, -1, 0, " ").strip ();
            } catch (GLib.RegexError e) {
                // ignore
            }
            if (s.length > 240) {
                s = s.substring (0, 240).strip () + "…";
            }
            return s;
        }

        private static string parse_error_response (
            string body,
            uint status_code,
            string reason,
            ElrondProvider provider
        ) {
            string detail = "";
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (body, -1);
                var root = parser.get_root ();
                if (root != null && root.get_node_type () == Json.NodeType.OBJECT) {
                    var obj = root.get_object ();
                    if (obj.has_member ("error") && !obj.get_null_member ("error")) {
                        detail = extract_error_node (obj);
                    } else {
                        detail = safe_get_string_member (obj, "message")
                            ?? safe_get_string_member (obj, "detail")
                            ?? "";
                    }
                }
            } catch (GLib.Error e) {
                detail = sanitize_plain_error_body (body);
            }

            if (detail.strip ().length == 0) {
                detail = sanitize_plain_error_body (body);
            }

            if (detail.length > 0) {
                return "%s Error (HTTP %u): %s".printf (provider.get_display_name (), status_code, detail);
            }
            return "%s Error (HTTP %u: %s)".printf (provider.get_display_name (), status_code, reason);
        }

        public static string build_slide_draft_prompt (
            Presentation pres,
            SlideModel? slide,
            string topic
        ) {
            var sb = new GLib.StringBuilder ();
            sb.append_printf ("Presentation Title: %s\n", pres.title);
            sb.append_printf ("Authoring Engine: %s\n", pres.engine.display_name ());

            string context = extract_slide_context (pres, slide);
            if (context.length > 0) {
                sb.append ("\nCurrent Slide Context:\n");
                sb.append (context);
                sb.append ("\n");
            }

            sb.append ("\nTask: Draft concise, presentation-ready slide content for the following topic.\n");
            if (pres.engine == EngineKind.CANVAS) {
                sb.append ("Format as plain text with a clear title on the first line followed by 3-5 concise bullet points (using '• '). Do not wrap in markdown code fences.\n");
            } else if (pres.engine == EngineKind.WEB_MARKDOWN) {
                sb.append ("Format as a single Markdown slide starting with '## Title' followed by concise bullet points. Do not include '---' slide separators or code fences.\n");
            } else {
                sb.append ("Format as a LaTeX Beamer frame (\\begin{frame}{Title} ... \\end{frame}) with concise itemize bullets. Do not wrap in markdown code fences.\n");
            }

            if (topic.strip ().length > 0) {
                sb.append_printf ("\nTopic / Instructions: %s\n", topic.strip ());
            }
            return sb.str;
        }

        public static string build_speaker_notes_prompt (
            Presentation pres,
            SlideModel? slide,
            string extra_instructions = ""
        ) {
            var sb = new GLib.StringBuilder ();
            sb.append_printf ("Presentation Title: %s\n", pres.title);
            string context = extract_slide_context (pres, slide);
            if (context.length > 0) {
                sb.append ("\nSlide Content:\n");
                sb.append (context);
                sb.append ("\n");
            }
            sb.append ("\nTask: Write clear, natural speaker notes (2-4 sentences) for the presenter to say while showing this slide.\n");
            if (extra_instructions.strip ().length > 0) {
                sb.append_printf ("\nAdditional focus: %s\n", extra_instructions.strip ());
            }
            return sb.str;
        }

        public static string build_refine_prompt (
            Presentation pres,
            SlideModel? slide,
            string instruction
        ) {
            var sb = new GLib.StringBuilder ();
            sb.append_printf ("Presentation Title: %s\n", pres.title);
            sb.append_printf ("Authoring Engine: %s\n", pres.engine.display_name ());
            string context = extract_slide_context (pres, slide);
            if (context.length > 0) {
                sb.append ("\nCurrent Content:\n");
                sb.append (context);
                sb.append ("\n");
            }
            sb.append ("\nTask: Refine and tighten the slide content for clarity, punchiness, and visual scannability.\n");
            if (instruction.strip ().length > 0) {
                sb.append_printf ("\nRefinement goal: %s\n", instruction.strip ());
            }
            return sb.str;
        }

        private static Gee.ArrayList<string> extract_beamer_frames (string tex, out Gee.ArrayList<int> starts, out Gee.ArrayList<int> ends) {
            var frames = new Gee.ArrayList<string> ();
            starts = new Gee.ArrayList<int> ();
            ends = new Gee.ArrayList<int> ();
            int pos = 0;
            while (pos < tex.length) {
                int s = tex.index_of ("\\begin{frame}", pos);
                if (s < 0) break;
                int e = tex.index_of ("\\end{frame}", s);
                if (e < 0) break;
                int end_pos = e + "\\end{frame}".length;
                starts.add (s);
                ends.add (end_pos);
                frames.add (tex.substring (s, end_pos - s));
                pos = end_pos;
            }
            return frames;
        }

        private static string extract_slide_context (Presentation pres, SlideModel? slide) {
            var sb = new GLib.StringBuilder ();
            if (pres.engine == EngineKind.CANVAS && slide != null) {
                foreach (var item in slide.items) {
                    if (item.item_type == CanvasItemType.TEXT && item.text.strip ().length > 0) {
                        sb.append (item.text.strip ());
                        sb.append ("\n");
                    }
                }
            } else if (pres.engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                string md = pres.web_deck.markdown_source.strip ();
                if (md.length > 0) {
                    var slides = MarkdownRenderer.split_slides (md);
                    if (slides.size > 0) {
                        int idx = pres.current_slide_index.clamp (0, slides.size - 1);
                        string active_slide = slides[idx].strip ();
                        sb.append (active_slide.length > 1500 ? active_slide.substring (0, 1500) : active_slide);
                    }
                }
            } else if (pres.engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                string tex = pres.beamer_deck.tex_source.strip ();
                if (tex.length > 0) {
                    Gee.ArrayList<int> starts;
                    Gee.ArrayList<int> ends;
                    var frames = extract_beamer_frames (tex, out starts, out ends);
                    if (frames.size > 0) {
                        int idx = pres.preview_slide_index.clamp (0, frames.size - 1);
                        string active_frame = frames[idx].strip ();
                        sb.append (active_frame.length > 1500 ? active_frame.substring (0, 1500) : active_frame);
                    } else {
                        sb.append (tex.length > 1500 ? tex.substring (0, 1500) : tex);
                    }
                }
            }
            return sb.str.strip ();
        }

        private static string join_web_slides (Gee.ArrayList<string> slides) {
            var sb = new StringBuilder ();
            for (int i = 0; i < slides.size; i++) {
                if (i > 0) sb.append ("\n\n---\n\n");
                sb.append (slides[i].strip ());
            }
            sb.append ("\n");
            return sb.str;
        }

        public static void apply_ai_response_to_presentation (
            Presentation pres,
            SlideModel? slide,
            string response,
            HistoryManager? history = null,
            bool replace_active = false
        ) {
            string clean = response.strip ();
            if (clean.length == 0) return;

            if (pres.engine == EngineKind.CANVAS) {
                SlideModel? target = slide;
                if (target == null && pres.slides.size > 0) {
                    int idx = pres.current_slide_index.clamp (0, pres.slides.size - 1);
                    target = pres.slides[idx];
                }
                if (target == null) {
                    target = new SlideModel ();
                    pres.slides.add (target);
                }

                if (replace_active) {
                    var to_remove = new Gee.ArrayList<CanvasItemModel> ();
                    foreach (var existing_item in target.items) {
                        if (existing_item.item_type == CanvasItemType.TEXT) {
                            to_remove.add (existing_item);
                        }
                    }
                    foreach (var rem in to_remove) {
                        if (history != null) {
                            history.push_and_execute (new RemoveItemCommand (target, rem));
                        } else {
                            target.items.remove (rem);
                        }
                    }
                }

                var theme = ThemePreset.get_by_id (pres.theme_id);
                var item = new CanvasItemModel (CanvasItemType.TEXT);
                item.x = 120.0;
                item.y = 220.0;
                item.width = 1680.0;
                item.height = 640.0;
                item.text = clean;
                item.font_family = theme.font_body;
                item.font_size = 30;
                item.color = theme.fg;

                if (history != null) {
                    history.push_and_execute (new AddItemCommand (target, item));
                } else {
                    target.items.add (item);
                }
                pres.dirty = true;
            } else if (pres.engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                string existing = pres.web_deck.markdown_source.strip ();
                if (replace_active && existing.length > 0) {
                    var slides = MarkdownRenderer.split_slides (existing);
                    if (slides.size > 0) {
                        int idx = pres.current_slide_index.clamp (0, slides.size - 1);
                        slides[idx] = clean;
                        pres.web_deck.markdown_source = join_web_slides (slides);
                    } else {
                        pres.web_deck.markdown_source = clean + "\n";
                    }
                } else if (existing.length > 0) {
                    pres.web_deck.markdown_source = existing + "\n\n---\n\n" + clean + "\n";
                } else {
                    pres.web_deck.markdown_source = clean + "\n";
                }
                pres.dirty = true;
                if (_instance != null) {
                    _instance.deck_content_updated (pres);
                }
            } else if (pres.engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                string frame_block = clean;
                if (!frame_block.contains ("\\begin{frame}")) {
                    frame_block = "\\begin{frame}{AI Draft}\n" + frame_block + "\n\\end{frame}";
                }
                string tex = pres.beamer_deck.tex_source;
                bool replaced = false;
                if (replace_active) {
                    Gee.ArrayList<int> starts;
                    Gee.ArrayList<int> ends;
                    var frames = extract_beamer_frames (tex, out starts, out ends);
                    if (frames.size > 0) {
                        int idx = pres.preview_slide_index.clamp (0, frames.size - 1);
                        string before = tex.substring (0, starts[idx]);
                        string after = tex.substring (ends[idx]);
                        pres.beamer_deck.tex_source = before + frame_block + after;
                        replaced = true;
                    }
                }
                if (!replaced) {
                    int end_doc_idx = tex.last_index_of ("\\end{document}");
                    if (end_doc_idx >= 0) {
                        string before = tex.substring (0, end_doc_idx).chomp ();
                        string after = tex.substring (end_doc_idx);
                        pres.beamer_deck.tex_source = before + "\n\n" + frame_block + "\n\n" + after;
                    } else {
                        pres.beamer_deck.tex_source = tex.chomp () + "\n\n" + frame_block + "\n";
                    }
                }
                pres.dirty = true;
                if (_instance != null) {
                    _instance.deck_content_updated (pres);
                }
            }
        }

        public static void apply_ai_notes_to_presentation (
            Presentation pres,
            SlideModel? slide,
            string response
        ) {
            string clean = response.strip ();
            if (clean.length == 0) return;

            if (pres.engine == EngineKind.CANVAS) {
                SlideModel? target = slide;
                if (target == null && pres.slides.size > 0) {
                    int idx = pres.current_slide_index.clamp (0, pres.slides.size - 1);
                    target = pres.slides[idx];
                }
                if (target != null) {
                    target.notes = clean;
                    pres.dirty = true;
                }
            } else if (pres.engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                string safe_notes = clean.replace ("-->", "-- >");
                string note_comment = "<!-- notes: " + safe_notes + " -->";
                string existing = pres.web_deck.markdown_source.strip ();
                if (existing.length == 0) {
                    pres.web_deck.markdown_source = note_comment + "\n";
                } else {
                    var slides = MarkdownRenderer.split_slides (existing);
                    int idx = pres.current_slide_index.clamp (0, slides.size - 1);
                    string target_slide = slides[idx];
                    try {
                        var notes_re = new GLib.Regex ("<!--\\s*notes:\\s*[\\s\\S]*?-->", GLib.RegexCompileFlags.CASELESS);
                        if (notes_re.match (target_slide)) {
                            target_slide = notes_re.replace (target_slide, -1, 0, note_comment);
                        } else {
                            target_slide = target_slide.strip () + "\n\n" + note_comment;
                        }
                    } catch (GLib.RegexError e) {
                        target_slide = target_slide.strip () + "\n\n" + note_comment;
                    }
                    slides[idx] = target_slide;
                    pres.web_deck.markdown_source = join_web_slides (slides);
                }
                pres.dirty = true;
                if (_instance != null) {
                    _instance.deck_content_updated (pres);
                }
            } else if (pres.engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                pres.beamer_deck.per_page_notes[pres.preview_slide_index] = clean;
                pres.dirty = true;
                if (_instance != null) {
                    _instance.deck_content_updated (pres);
                }
            }
        }
    }
}
