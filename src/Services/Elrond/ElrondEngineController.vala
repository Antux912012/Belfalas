/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using GLib;
using Soup;
using Json;
using Gee;

namespace Belfalas.Services {

    public enum ElrondEngineKind {
        AUTO_DETECT,
        OLLAMA,
        LM_STUDIO,
        LLAMA_CPP,
        VLLM,
        MANAGED_LLAMA;

        public string get_display_name () {
            switch (this) {
                case OLLAMA: return "Ollama";
                case LM_STUDIO: return "LM Studio";
                case LLAMA_CPP: return "llama.cpp";
                case VLLM: return "vLLM";
                case MANAGED_LLAMA: return "Belfalas Managed llama.cpp";
                case AUTO_DETECT:
                default: return "Auto-Detect";
            }
        }
    }

    /**
     * Local AI Server & Managed llama-server Controller.
     *
     * Auto-detects running local inference servers (Ollama :11434, LM Studio :1234,
     * llama.cpp :8081, vLLM :8000) and manages a local `llama-server` process with
     * hardware-tiered optimization and automatic Vulkan -> CPU fallback.
     */
    public class ElrondEngineController : GLib.Object {
        private const size_t MAX_STDERR_BYTES = 65536;
        private static ElrondEngineController? _instance = null;

        private Soup.Session soup_session;
        private Subprocess? managed_server_process = null;
        private string managed_server_launch_key = "";
        private StringBuilder managed_stderr_buf = new StringBuilder ();
        private int managed_last_exit_code = 0;
        private bool hardware_probed_with_binary = false;

        public signal void status_updated (string status_text, bool is_busy, double progress_fraction);
        public signal void hardware_probe_updated (ElrondHardwareProbeResult result);

        public bool is_ready { get; private set; default = false; }
        public bool is_managed_running { get { return managed_server_process != null; } }
        public ElrondEngineKind active_engine { get; private set; default = ElrondEngineKind.AUTO_DETECT; }
        public string active_endpoint { get; private set; default = ""; }
        public string active_model_name { get; private set; default = ""; }
        public string active_display_name { get; private set; default = "Local AI"; }
        public ElrondHardwareProbeResult? hardware_probe_result { get; private set; default = null; }

        private ElrondEngineController () {
            soup_session = new Soup.Session () {
                idle_timeout = 30,
                timeout = 45
            };

            var application = GLib.Application.get_default ();
            if (application != null) {
                application.shutdown.connect (() => {
                    stop_daemon ();
                });
            }
        }

        public static ElrondEngineController get_default () {
            if (_instance == null) {
                _instance = new ElrondEngineController ();
            }
            return _instance;
        }

        public async ElrondHardwareProbeResult ensure_hardware_probe_async (bool force_reprobe = false) {
            if (hardware_probe_result != null && !force_reprobe && hardware_probed_with_binary) {
                return hardware_probe_result;
            }
            string? binary = find_llama_server_binary ();
            hardware_probed_with_binary = (binary != null);
            var res = yield ElrondHardwareProbe.probe_async (binary);
            hardware_probe_result = res;
            hardware_probe_updated (res);
            return res;
        }

        public void stop_daemon () {
            is_ready = false;
            active_endpoint = "";
            active_model_name = "";
            active_display_name = "Local AI";
            stop_managed_process_only ();
        }

        private void stop_managed_process_only () {
            if (managed_server_process != null) {
                managed_server_process.force_exit ();
                managed_server_process = null;
                managed_server_launch_key = "";
            }
        }

        /**
         * Probes localhost for running AI engines:
         * Ollama (:11434), LM Studio (:1234), llama.cpp (:8081), vLLM (:8000).
         */
        public async bool probe_servers_async () {
            status_updated ("Probing local AI servers...", true, 0.2);

            bool connected = yield probe_ollama_async ();
            if (!connected) {
                connected = yield probe_lm_studio_async ();
            }
            if (!connected) {
                connected = yield probe_llama_cpp_async ();
            }
            if (!connected) {
                connected = yield probe_vllm_async ();
            }

            if (connected) {
                is_ready = true;
                status_updated ("Connected to %s (%s)".printf (active_display_name, active_model_name), false, 1.0);
            } else {
                is_ready = false;
                status_updated ("No local AI server detected on ports 11434, 1234, 8081, or 8000.", false, 0.0);
            }
            return connected;
        }

        public async bool start_managed_server_async (
            string model_path,
            bool auto_optimize = true,
            ElrondComputeMode compute_mode = ElrondComputeMode.AUTO
        ) {
            if (model_path.length == 0 || !FileUtils.test (model_path, FileTest.IS_REGULAR)) {
                status_updated ("Select and download a local GGUF model before starting llama-server.", false, 0.0);
                return false;
            }

            string launch_key = "%s|%s|%s".printf (
                model_path,
                auto_optimize.to_string (),
                compute_mode.to_string_id ()
            );
            if (managed_server_process != null && managed_server_launch_key != launch_key) {
                stop_managed_process_only ();
            }

            var probe_res = yield ensure_hardware_probe_async ();
            bool using_cpu_only = !auto_optimize && compute_mode == ElrondComputeMode.CPU;
            bool allow_cpu_retry = !using_cpu_only &&
                probe_res.selected_device != null &&
                probe_res.effective_tier != ElrondHardwareTier.TIER_5_LEGACY_OR_CPU;

            if (managed_server_process == null) {
                bool started = yield start_and_wait_managed_server_async (
                    model_path, probe_res, auto_optimize, compute_mode, false
                );
                if (started) {
                    is_ready = true;
                    return true;
                }

                if (allow_cpu_retry) {
                    GLib.debug ("llama-server Vulkan startup failed (exit=%d), stderr:\n%s",
                        managed_last_exit_code, managed_stderr_buf.str);
                    GLib.warning ("Vulkan initialization failed for llama-server; retrying in CPU fallback mode.");
                    stop_managed_process_only ();
                    status_updated ("Vulkan initialization failed. Retrying in CPU mode...", true, 0.2);

                    bool cpu_started = yield start_and_wait_managed_server_async (
                        model_path, probe_res, auto_optimize, compute_mode, true
                    );
                    if (cpu_started) {
                        is_ready = true;
                        return true;
                    }
                }

                stop_managed_process_only ();
                is_ready = false;
                return false;
            }

            string detected_model = "";
            if (yield probe_http_status_ok_async ("http://127.0.0.1:8081/health")) {
                yield probe_http_endpoint_async ("http://127.0.0.1:8081/v1/models", out detected_model);
                active_engine = ElrondEngineKind.MANAGED_LLAMA;
                active_display_name = "Belfalas Managed llama.cpp";
                active_endpoint = "http://127.0.0.1:8081/v1";
                active_model_name = detected_model.length > 0
                    ? detected_model : GLib.Path.get_basename (model_path);
                is_ready = true;
                return true;
            }
            return false;
        }

        private async bool start_and_wait_managed_server_async (
            string model_path,
            ElrondHardwareProbeResult probe_res,
            bool auto_optimize,
            ElrondComputeMode compute_mode,
            bool force_cpu_fallback
        ) {
            string? binary = find_llama_server_binary ();
            if (binary == null) {
                status_updated (
                    "llama-server binary not found in $XDG_DATA_HOME/belfalas/bin or PATH.",
                    false,
                    0.0
                );
                return false;
            }

            managed_stderr_buf.truncate (0);
            managed_last_exit_code = 0;

            string[] argv = ElrondOptimizer.build_optimized_argv (
                binary,
                model_path,
                find_preset_for_model_path (model_path),
                probe_res,
                auto_optimize,
                compute_mode,
                force_cpu_fallback
            );

            try {
                managed_server_process = new Subprocess.newv (
                    argv, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE
                );
                managed_server_launch_key = "%s|%s|%s".printf (
                    model_path,
                    auto_optimize.to_string (),
                    compute_mode.to_string_id ()
                );
                monitor_managed_output.begin (new DataInputStream (managed_server_process.get_stdout_pipe ()), false);
                monitor_managed_output.begin (new DataInputStream (managed_server_process.get_stderr_pipe ()), true);
                watch_managed_process.begin (managed_server_process);
            } catch (GLib.Error e) {
                managed_server_process = null;
                status_updated ("Could not start llama-server: %s".printf (e.message), false, 0.0);
                return false;
            }

            status_updated ("Starting llama-server...", true, 0.15);
            for (int attempt = 0; attempt < 30; attempt++) {
                if (managed_server_process == null) {
                    break;
                }
                if (!force_cpu_fallback && ElrondOptimizer.is_vulkan_failure_stderr (managed_stderr_buf.str)) {
                    break;
                }
                if (yield probe_http_status_ok_async ("http://127.0.0.1:8081/health")) {
                    string detected_model = "";
                    yield probe_http_endpoint_async ("http://127.0.0.1:8081/v1/models", out detected_model);
                    active_engine = ElrondEngineKind.MANAGED_LLAMA;
                    active_display_name = "Belfalas Managed llama.cpp";
                    active_endpoint = "http://127.0.0.1:8081/v1";
                    active_model_name = detected_model.length > 0
                        ? detected_model : GLib.Path.get_basename (model_path);
                    status_updated ("Managed llama.cpp ready (%s)".printf (active_model_name), false, 1.0);
                    return true;
                }
                yield delay_async (500);
            }
            if (!force_cpu_fallback) {
                status_updated ("llama-server did not become ready within 15 seconds.", false, 0.0);
            }
            return false;
        }

        private async bool probe_http_status_ok_async (string url) {
            uint tid = 0;
            try {
                var msg = new Soup.Message ("GET", url);
                var cancellable = new Cancellable ();
                tid = Timeout.add (1000, () => {
                    tid = 0;
                    cancellable.cancel ();
                    return Source.REMOVE;
                });
                Bytes bytes = yield soup_session.send_and_read_async (msg, Priority.DEFAULT, cancellable);
                return msg.status_code == Soup.Status.OK && bytes != null;
            } catch (Error e) {
                return false;
            } finally {
                if (tid != 0) {
                    Source.remove (tid);
                }
            }
        }

        private async void monitor_managed_output (DataInputStream stream, bool is_stderr = false) {
            try {
                while (true) {
                    string? line = yield stream.read_line_async (Priority.DEFAULT, null);
                    if (line == null) {
                        break;
                    }
                    if (is_stderr) {
                        managed_stderr_buf.append (line);
                        managed_stderr_buf.append_c ('\n');
                        if (managed_stderr_buf.len > MAX_STDERR_BYTES) {
                            ssize_t excess = (ssize_t) (managed_stderr_buf.len - MAX_STDERR_BYTES);
                            managed_stderr_buf.erase (0, excess);
                        }
                    }
                }
            } catch (GLib.Error e) {
                GLib.debug ("Could not read llama-server output: %s", e.message);
            }
        }

        private async void watch_managed_process (Subprocess process) {
            try {
                yield process.wait_async (null);
                if (process.get_if_exited ()) {
                    managed_last_exit_code = process.get_exit_status ();
                } else {
                    managed_last_exit_code = -1;
                }
            } catch (GLib.Error e) {
                managed_last_exit_code = -1;
            }
            if (managed_server_process == process) {
                managed_server_process = null;
                managed_server_launch_key = "";
                is_ready = false;
                status_updated ("Managed llama-server stopped.", false, 0.0);
            }
        }

        private async void delay_async (uint milliseconds) {
            Timeout.add (milliseconds, () => {
                delay_async.callback ();
                return Source.REMOVE;
            });
            yield;
        }

        private static LocalModelPreset? find_preset_for_model_path (string model_path) {
            string parent = GLib.Path.get_basename (GLib.Path.get_dirname (model_path));
            foreach (var preset in LocalModelManager.get_catalog ()) {
                if (preset.id == parent) {
                    return preset;
                }
            }
            return null;
        }

        private async bool probe_ollama_async () {
            string detected_model = "";
            bool ok = yield probe_http_endpoint_async ("http://127.0.0.1:11434/api/tags", out detected_model);
            if (!ok) {
                ok = yield probe_http_endpoint_async ("http://127.0.0.1:11434/v1/models", out detected_model);
            }
            if (ok) {
                active_engine = ElrondEngineKind.OLLAMA;
                active_display_name = "Ollama";
                active_endpoint = "http://127.0.0.1:11434/v1";
                active_model_name = (detected_model.length > 0) ? detected_model : "qwen2.5-coder:latest";
                return true;
            }
            return false;
        }

        private async bool probe_lm_studio_async () {
            string detected_model = "";
            bool ok = yield probe_http_endpoint_async ("http://127.0.0.1:1234/v1/models", out detected_model);
            if (ok) {
                active_engine = ElrondEngineKind.LM_STUDIO;
                active_display_name = "LM Studio";
                active_endpoint = "http://127.0.0.1:1234/v1";
                active_model_name = (detected_model.length > 0) ? detected_model : "default";
                return true;
            }
            return false;
        }

        private async bool probe_llama_cpp_async () {
            string detected_model = "";
            bool ok = yield probe_http_endpoint_async ("http://127.0.0.1:8081/v1/models", out detected_model);
            if (ok) {
                active_engine = ElrondEngineKind.LLAMA_CPP;
                active_display_name = "llama.cpp";
                active_endpoint = "http://127.0.0.1:8081/v1";
                active_model_name = (detected_model.length > 0) ? detected_model : "default";
                return true;
            }
            return false;
        }

        private async bool probe_vllm_async () {
            string detected_model = "";
            bool ok = yield probe_http_endpoint_async ("http://127.0.0.1:8000/v1/models", out detected_model);
            if (ok) {
                active_engine = ElrondEngineKind.VLLM;
                active_display_name = "vLLM";
                active_endpoint = "http://127.0.0.1:8000/v1";
                active_model_name = (detected_model.length > 0) ? detected_model : "Amazon-FMR/Ergo";
                return true;
            }
            return false;
        }

        private async bool probe_http_endpoint_async (string url, out string detected_model) {
            detected_model = "";
            uint tid = 0;
            try {
                var msg = new Soup.Message ("GET", url);
                var cancellable = new Cancellable ();

                tid = Timeout.add (2000, () => {
                    tid = 0;
                    cancellable.cancel ();
                    return Source.REMOVE;
                });

                Bytes bytes = yield soup_session.send_and_read_async (msg, Priority.DEFAULT, cancellable);
                if (msg.status_code == Soup.Status.OK && bytes != null) {
                    detected_model = extract_model_from_json (bytes);
                    return true;
                }
            } catch (Error e) {
            } finally {
                if (tid != 0) {
                    Source.remove (tid);
                }
            }
            return false;
        }

        private static string? json_first_element_string (Json.Object obj, string array_member, string item_member) {
            if (!obj.has_member (array_member) || obj.get_null_member (array_member)) return null;
            var arr_node = obj.get_member (array_member);
            if (arr_node == null || arr_node.get_node_type () != Json.NodeType.ARRAY) return null;
            var arr = arr_node.get_array ();
            if (arr.get_length () == 0) return null;
            var first_node = arr.get_element (0);
            if (first_node == null || first_node.get_node_type () != Json.NodeType.OBJECT) return null;
            var first = first_node.get_object ();
            if (!first.has_member (item_member) || first.get_null_member (item_member)) return null;
            var val_node = first.get_member (item_member);
            if (val_node == null || val_node.get_node_type () != Json.NodeType.VALUE) return null;
            return val_node.get_string ();
        }

        private static string extract_model_from_json (Bytes bytes) {
            try {
                unowned uint8[] data = bytes.get_data ();
                if (data.length == 0) return "";
                string text = ((string) data).make_valid ((ssize_t) data.length);

                var parser = new Json.Parser ();
                parser.load_from_data (text, -1);
                var root = parser.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                    return "";
                }
                var obj = root.get_object ();

                string? name = json_first_element_string (obj, "models", "name");
                if (name != null) return name;

                string? id = json_first_element_string (obj, "data", "id");
                if (id != null) return id;
            } catch (Error e) {}
            return "";
        }

        public static bool is_binary_runnable (string bin_path) {
            if (!FileUtils.test (bin_path, FileTest.IS_EXECUTABLE)) {
                return false;
            }
            try {
                string[] argv = { bin_path, "--version" };
                var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE);
                var proc = launcher.spawnv (argv);
                var cancellable = new GLib.Cancellable ();
                var done_mutex = GLib.Mutex ();
                var done_cond = GLib.Cond ();
                bool finished = false;

                var watchdog = new GLib.Thread<void*> ("belfalas-bin-watchdog", () => {
                    int64 end_time = GLib.get_monotonic_time () + 1500 * 1000;
                    done_mutex.lock ();
                    while (!finished) {
                        if (!done_cond.wait_until (done_mutex, end_time)) {
                            cancellable.cancel ();
                            break;
                        }
                    }
                    done_mutex.unlock ();
                    return null;
                });

                bool ok = false;
                try {
                    proc.wait (cancellable);
                    ok = (proc.get_if_exited () && proc.get_exit_status () == 0);
                } catch (GLib.IOError.CANCELLED e) {
                    proc.force_exit ();
                }
                done_mutex.lock ();
                finished = true;
                done_cond.signal ();
                done_mutex.unlock ();
                watchdog.join ();
                return ok;
            } catch (Error e) {
                return false;
            }
        }

        public static string? find_llama_server_binary () {
            string managed_binary = GLib.Path.build_filename (
                Environment.get_user_data_dir (), "belfalas", "bin", "llama-server"
            );
            if (is_binary_runnable (managed_binary)) {
                return managed_binary;
            }
            string? in_path = Environment.find_program_in_path ("llama-server");
            if (in_path != null && is_binary_runnable (in_path)) {
                return in_path;
            }
            string[] common_paths = { "/usr/local/bin/llama-server", "/usr/bin/llama-server" };
            foreach (string p in common_paths) {
                if (is_binary_runnable (p)) {
                    return p;
                }
            }
            return null;
        }
    }
}
