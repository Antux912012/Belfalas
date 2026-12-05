/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Widgets {

    public enum MathChemMode {
        AUTO,
        MATH,
        CHEMISTRY
    }

    public enum MathChemOutputFormat {
        LATEX_DISPLAY,
        LATEX_INLINE,
        LATEX_MHCHEM,
        LATEX_EQUATION,
        MARKDOWN_SUBSUP,
        MARKDOWN_UNICODE
    }

    internal class MathChemPreset : GLib.Object {
        public string title { get; set; }
        public string category { get; set; }
        public string natural_input { get; set; }
        public MathChemMode mode { get; set; }
        public string description { get; set; }

        public MathChemPreset (
            string title,
            string category,
            string natural_input,
            MathChemMode mode,
            string description
        ) {
            this.title = title;
            this.category = category;
            this.natural_input = natural_input;
            this.mode = mode;
            this.description = description;
        }
    }

    internal class MathChemEngine : GLib.Object {
        private static GLib.Regex? detect_chem_rx = null;
        private static GLib.Regex? detect_ion_rx = null;
        private static GLib.Regex? pderiv2_rx = null;
        private static GLib.Regex? pderiv_rx = null;
        private static GLib.Regex? dderiv_rx = null;
        private static GLib.Regex? exp_rx = null;
        private static GLib.Regex? sub_rx = null;
        private static GLib.Regex? ws_rx = null;
        private static GLib.Regex? rx_math_tokens = null;
        private static GLib.HashTable<string, string>? map_math_tokens = null;
        private static GLib.Regex? rx_greek_unicode = null;
        private static GLib.HashTable<string, string>? map_greek_unicode = null;
        private static GLib.Regex? rx_exp_grp = null;
        private static GLib.Regex? rx_sub_grp = null;
        private static GLib.Regex? rx_exp_simple = null;
        private static GLib.Regex? rx_sub_simple = null;
        private static GLib.Regex? cached_rem_sup_rx = null;
        private static GLib.Regex? cached_rem_sub_rx = null;
        private static GLib.Regex? cached_latex_cmd_rx = null;
        private static Gee.HashMap<string, string>? cached_html_sym_table = null;

        public static Gee.ArrayList<MathChemPreset> get_presets () {
            var list = new Gee.ArrayList<MathChemPreset> ();

            // Mathematics, Physics & ML Presets
            list.add (new MathChemPreset ("Quadratic Formula", "Math", "x = (-b +- sqrt(b^2 - 4*a*c)) / (2*a)", MathChemMode.MATH, "Roots of a quadratic equation"));
            list.add (new MathChemPreset ("Gaussian Normal PDF", "Math", "f(x) = (1 / (sigma * sqrt(2*pi))) * exp(-((x - mu)^2) / (2*sigma^2))", MathChemMode.MATH, "Normal probability density function"));
            list.add (new MathChemPreset ("Definite Gaussian Integral", "Math", "int(0, inf) e^(-x^2) dx = sqrt(pi) / 2", MathChemMode.MATH, "Improper Gaussian integral"));
            list.add (new MathChemPreset ("2x2 Rotation Matrix", "Math", "R(theta) = matrix([cos(theta), -sin(theta)], [sin(theta), cos(theta)])", MathChemMode.MATH, "2D Euclidean rotation matrix"));
            list.add (new MathChemPreset ("Bayes' Theorem", "Math", "P(A|B) = (P(B|A) * P(A)) / P(B)", MathChemMode.MATH, "Conditional probability inversion"));
            list.add (new MathChemPreset ("Physics: Wave Equation", "Physics", "partial^2 u / partial t^2 = c^2 * nabla^2 u", MathChemMode.MATH, "Second-order wave propagation PDE"));
            list.add (new MathChemPreset ("Physics: Planck-Einstein Relation", "Physics", "E = h * nu = (h * c) / lambda", MathChemMode.MATH, "Photon energy-frequency-wavelength relation"));
            list.add (new MathChemPreset ("ML: Cross-Entropy Loss", "ML", "L = -sum(i=1, n) y_i * log(hat(y)_i)", MathChemMode.MATH, "Classification negative log-likelihood objective"));
            list.add (new MathChemPreset ("ML: Scaled Dot-Product Attention", "ML", "Attention(Q, K, V) = softmax((Q * K^T) / sqrt(d_k)) * V", MathChemMode.MATH, "Transformer self-attention mechanism"));

            // Chemistry (mhchem) Presets
            list.add (new MathChemPreset ("Photosynthesis", "Chemistry", "6CO2(g) + 6H2O(l) ->[h*nu][chlorophyll] C6H12O6(aq) + 6O2(g)", MathChemMode.CHEMISTRY, "Light-driven glucose synthesis"));
            list.add (new MathChemPreset ("Haber-Bosch Ammonia", "Chemistry", "N2(g) + 3H2(g) <=>[Fe][450 C] 2NH3(g)", MathChemMode.CHEMISTRY, "Catalytic ammonia equilibrium"));
            list.add (new MathChemPreset ("Acetic Acid Equilibrium", "Chemistry", "CH3COOH(aq) + H2O(l) <=> CH3COO^-(aq) + H3O^+(aq)", MathChemMode.CHEMISTRY, "Weak acid dissociation"));
            list.add (new MathChemPreset ("Redox Permanganate", "Chemistry", "MnO4^-(aq) + 5Fe^2+(aq) + 8H^+(aq) -> Mn^2+(aq) + 5Fe^3+(aq) + 4H2O(l)", MathChemMode.CHEMISTRY, "Balanced acidic redox reaction"));
            list.add (new MathChemPreset ("Silver Chloride Precipitation", "Chemistry", "Ag^+(aq) + Cl^-(aq) -> AgCl(v)", MathChemMode.CHEMISTRY, "Insoluble salt precipitation"));

            return list;
        }

        public static MathChemMode detect_mode (string input) {
            string s = input.strip ();
            if (s.length == 0) return MathChemMode.MATH;
            if (s.has_prefix ("\\ce{")) return MathChemMode.CHEMISTRY;

            if (s.contains ("(aq)") || s.contains ("(s)") || s.contains ("(l)") || s.contains ("(g)") ||
                s.contains ("(v)") || s.contains ("->[") || s.contains ("<=>")) {
                return MathChemMode.CHEMISTRY;
            }

            string[] math_keywords = {
                "sqrt(", "int(", "sum(", "prod(", "lim(", "matrix(", "binom(",
                "sin(", "cos(", "tan(", "log(", "ln(", "exp(", "\\frac", "\\int",
                "\\sum", "sigma", "alpha", "beta", "theta", "pi", "nabla", "partial",
                "=", "<=", ">=", "!=", "+-", "softmax("
            };
            foreach (string kw in math_keywords) {
                if (s.contains (kw)) return MathChemMode.MATH;
            }

            try {
                if (detect_chem_rx == null) {
                    detect_chem_rx = new GLib.Regex ("\\b[0-9]*([A-Z][a-z]?[0-9]+)([A-Z][a-z]?[0-9]*)+(\\^[0-9]*[+-])?\\b|\\b[0-9]*[A-Z][a-z]?([A-Z][a-z]?[0-9]+)+(\\^[0-9]*[+-])?\\b");
                }
                if (detect_chem_rx.match (s)) return MathChemMode.CHEMISTRY;
                if (detect_ion_rx == null) {
                    detect_ion_rx = new GLib.Regex ("\\b[A-Z][a-zA-Z0-9]*\\^[0-9]*[+-]");
                }
                if (detect_ion_rx.match (s)) return MathChemMode.CHEMISTRY;
            } catch (GLib.RegexError e) {}

            return MathChemMode.MATH;
        }

        public static string strip_outer_delimiters (string input) {
            string s = input.strip ();
            if (s.has_prefix ("$$") && s.has_suffix ("$$") && s.length >= 4) {
                s = s.substring (2, s.length - 4).strip ();
            } else if (s.has_prefix ("$") && s.has_suffix ("$") && s.length >= 2) {
                s = s.substring (1, s.length - 2).strip ();
            }
            if (s.has_prefix ("\\ce{") && s.has_suffix ("}") && s.length >= 5) {
                s = s.substring (4, s.length - 5).strip ();
            }
            return s;
        }

        public static string convert (string natural_input, MathChemMode mode, MathChemOutputFormat format) {
            string trimmed = natural_input.strip ();
            if (trimmed.length == 0) return "";
            MathChemMode effective = (mode == MathChemMode.AUTO) ? detect_mode (trimmed) : mode;
            string clean = strip_outer_delimiters (trimmed);

            switch (format) {
                case MathChemOutputFormat.LATEX_DISPLAY:
                    string body = (effective == MathChemMode.CHEMISTRY)
                        ? natural_chem_to_latex (clean)
                        : natural_math_to_latex (clean);
                    return "$$\n" + body + "\n$$";
                case MathChemOutputFormat.LATEX_INLINE:
                    string body = (effective == MathChemMode.CHEMISTRY)
                        ? natural_chem_to_latex (clean)
                        : natural_math_to_latex (clean);
                    return "$" + body + "$";
                case MathChemOutputFormat.LATEX_MHCHEM:
                    return "$$\\ce{" + natural_chem_to_mhchem (clean) + "}$$";
                case MathChemOutputFormat.LATEX_EQUATION:
                    string body = (effective == MathChemMode.CHEMISTRY)
                        ? natural_chem_to_latex (clean)
                        : natural_math_to_latex (clean);
                    return "\\begin{equation}\n  " + body + "\n\\end{equation}";
                case MathChemOutputFormat.MARKDOWN_SUBSUP:
                    return (effective == MathChemMode.CHEMISTRY)
                        ? natural_chem_to_markdown (clean, false)
                        : natural_math_to_markdown (clean, false);
                case MathChemOutputFormat.MARKDOWN_UNICODE:
                    return (effective == MathChemMode.CHEMISTRY)
                        ? natural_chem_to_markdown (clean, true)
                        : natural_math_to_markdown (clean, true);
                default:
                    return "$$\n" + natural_math_to_latex (clean) + "\n$$";
            }
        }

        public static string natural_math_to_latex (string input) {
            string s = input.strip ();
            if (s.length == 0) return "";

            s = expand_matrices (s);
            s = expand_two_arg_func (s, "int", "\\int_{", "}^{", "}");
            s = expand_two_arg_func (s, "integral", "\\int_{", "}^{", "}");
            s = expand_two_arg_func (s, "sum", "\\sum_{", "}^{", "}");
            s = expand_two_arg_func (s, "prod", "\\prod_{", "}^{", "}");
            s = expand_two_arg_func (s, "frac", "\\frac{", "}{", "}");
            s = expand_two_arg_func (s, "binom", "\\binom{", "}{", "}");
            s = expand_two_arg_func (s, "root", "\\sqrt[", "]{", "}");

            s = expand_one_arg_func (s, "lim", "\\lim_{", "}");
            s = expand_one_arg_func (s, "sqrt", "\\sqrt{", "}");
            s = expand_one_arg_func (s, "cbrt", "\\sqrt[3]{", "}");
            s = expand_one_arg_func (s, "vec", "\\vec{", "}");
            s = expand_one_arg_func (s, "hat", "\\hat{", "}");
            s = expand_one_arg_func (s, "bar", "\\bar{", "}");
            s = expand_one_arg_func (s, "abs", "\\left|", "\\right|");
            s = expand_one_arg_func (s, "norm", "\\left\\|", "\\right\\|");

            try {
                if (pderiv2_rx == null) pderiv2_rx = new GLib.Regex ("partial\\^2\\s*([a-zA-Z0-9_]+)\\s*/\\s*partial\\s*([a-zA-Z0-9_]+)\\^2");
                s = pderiv2_rx.replace (s, -1, 0, "\\\\frac{\\\\partial^2 \\1}{\\\\partial \\2^2}");
                if (pderiv_rx == null) pderiv_rx = new GLib.Regex ("partial\\s*([a-zA-Z0-9_]*)\\s*/\\s*partial\\s*([a-zA-Z0-9_]+)");
                s = pderiv_rx.replace (s, -1, 0, "\\\\frac{\\\\partial \\1}{\\\\partial \\2}");
                if (dderiv_rx == null) dderiv_rx = new GLib.Regex ("\\bd([a-zA-Z0-9_]*)\\s*/\\s*d([a-zA-Z0-9_]+)\\b");
                s = dderiv_rx.replace (s, -1, 0, "\\\\frac{d\\1}{d\\2}");
            } catch (GLib.RegexError e) {}

            s = convert_natural_fractions (s);
            s = convert_script_groups (s, '^');
            s = convert_script_groups (s, '_');

            try {
                if (exp_rx == null) exp_rx = new GLib.Regex ("\\^([+-]?[a-zA-Z0-9]+)");
                s = exp_rx.replace (s, -1, 0, "^{\\1}");
                if (sub_rx == null) sub_rx = new GLib.Regex ("_([a-zA-Z0-9]+)");
                s = sub_rx.replace (s, -1, 0, "_{\\1}");
            } catch (GLib.RegexError e) {}

            s = s.replace ("<=>", "\\iff ");
            s = s.replace ("<->", "\\leftrightarrow ");
            s = s.replace ("=>", "\\implies ");
            s = s.replace ("->", "\\to ");
            s = s.replace ("<-", "\\leftarrow ");
            s = s.replace ("+-", "\\pm ");
            s = s.replace ("-+", "\\mp ");
            s = s.replace ("!=", "\\neq ");
            s = s.replace ("<=", "\\leq ");
            s = s.replace (">=", "\\geq ");
            s = s.replace ("~=", "\\approx ");
            s = s.replace ("==", "\\equiv ");
            s = s.replace ("*", " \\cdot ");
            s = replace_math_identifiers (s);

            try {
                if (ws_rx == null) ws_rx = new GLib.Regex ("  +");
                s = ws_rx.replace (s, -1, 0, " ");
            } catch (GLib.RegexError e) {}

            return s.strip ();
        }

        private static string expand_matrices (string input) {
            string s = input;
            int idx = s.index_of ("matrix(");
            while (idx >= 0) {
                int open_p = idx + 6;
                int close_p = find_matching_delimiter (s, open_p, '(', ')');
                if (close_p < 0) break;
                string inner = s.substring (open_p + 1, close_p - open_p - 1).strip ();
                var rows = new Gee.ArrayList<string> ();
                if (inner.contains ("[")) {
                    int pos = 0;
                    while (pos < inner.length) {
                        int b_start = inner.index_of ("[", pos);
                        if (b_start < 0) break;
                        int b_end = find_matching_delimiter (inner, b_start, '[', ']');
                        if (b_end < 0) break;
                        string row_content = inner.substring (b_start + 1, b_end - b_start - 1);
                        string[] cells = row_content.split (",");
                        var cell_list = new Gee.ArrayList<string> ();
                        foreach (string c in cells) cell_list.add (natural_math_to_latex (c.strip ()));
                        rows.add (string.joinv (" & ", cell_list.to_array ()));
                        pos = b_end + 1;
                    }
                } else {
                    foreach (string r in inner.split (";")) {
                        var cell_list = new Gee.ArrayList<string> ();
                        foreach (string c in r.split (",")) cell_list.add (natural_math_to_latex (c.strip ()));
                        rows.add (string.joinv (" & ", cell_list.to_array ()));
                    }
                }
                string matrix_latex = "\\begin{pmatrix} " + string.joinv (" \\\\ ", rows.to_array ()) + " \\end{pmatrix}";
                s = s.substring (0, idx) + matrix_latex + s.substring (close_p + 1);
                idx = s.index_of ("matrix(");
            }
            return s;
        }

        private static string expand_two_arg_func (string input, string func_name, string prefix, string mid, string suffix) {
            string s = input;
            string token = func_name + "(";
            int search_from = 0;
            while (search_from < s.length) {
                int idx = s.index_of (token, search_from);
                if (idx < 0) break;
                if (idx > 0 && (s[idx - 1] == '\\' || s[idx - 1].isalnum ())) {
                    search_from = idx + token.length;
                    continue;
                }
                int open_p = idx + func_name.length;
                int close_p = find_matching_delimiter (s, open_p, '(', ')');
                if (close_p < 0) break;
                string inner = s.substring (open_p + 1, close_p - open_p - 1);
                int comma_idx = find_top_level_comma (inner);
                if (comma_idx >= 0) {
                    string a1 = natural_math_to_latex (inner.substring (0, comma_idx).strip ());
                    string a2 = natural_math_to_latex (inner.substring (comma_idx + 1).strip ());
                    string rep = prefix + a1 + mid + a2 + suffix;
                    s = s.substring (0, idx) + rep + s.substring (close_p + 1);
                    search_from = idx + rep.length;
                } else {
                    search_from = close_p + 1;
                }
            }
            return s;
        }

        private static string expand_one_arg_func (string input, string func_name, string prefix, string suffix) {
            string s = input;
            string token = func_name + "(";
            int search_from = 0;
            while (search_from < s.length) {
                int idx = s.index_of (token, search_from);
                if (idx < 0) break;
                if (idx > 0 && (s[idx - 1] == '\\' || s[idx - 1].isalnum ())) {
                    search_from = idx + token.length;
                    continue;
                }
                int open_p = idx + func_name.length;
                int close_p = find_matching_delimiter (s, open_p, '(', ')');
                if (close_p < 0) break;
                string inner = natural_math_to_latex (s.substring (open_p + 1, close_p - open_p - 1).strip ());
                string rep = prefix + inner + suffix;
                s = s.substring (0, idx) + rep + s.substring (close_p + 1);
                search_from = idx + rep.length;
            }
            return s;
        }

        private static string convert_script_groups (string input, char op) {
            string s = input;
            string pat = "%c(".printf (op);
            int idx = s.index_of (pat);
            while (idx >= 0) {
                int open_p = idx + 1;
                int close_p = find_matching_delimiter (s, open_p, '(', ')');
                if (close_p < 0) break;
                string inner = natural_math_to_latex (s.substring (open_p + 1, close_p - open_p - 1));
                s = s.substring (0, idx) + "%c{%s}".printf (op, inner) + s.substring (close_p + 1);
                idx = s.index_of (pat);
            }
            return s;
        }

        private static string convert_natural_fractions (string input) {
            string s = input;
            int search_pos = 0;
            while (search_pos < s.length) {
                int slash = s.index_of ("/", search_pos);
                if (slash <= 0 || slash >= s.length - 1) break;
                int left_end = slash - 1;
                while (left_end >= 0 && s[left_end] == ' ') left_end--;
                if (left_end < 0) { search_pos = slash + 1; continue; }

                int left_start = left_end;
                string num_str = "";
                if (s[left_end] == ')') {
                    left_start = find_matching_delimiter_backward (s, left_end, '(', ')');
                    if (left_start < 0) { search_pos = slash + 1; continue; }
                    int fn_start = left_start;
                    while (fn_start > 0 && (s[fn_start - 1].isalnum () || s[fn_start - 1] == '\\')) fn_start--;
                    if (fn_start < left_start) {
                        left_start = fn_start;
                        num_str = s.substring (left_start, left_end - left_start + 1);
                    } else {
                        num_str = s.substring (left_start + 1, left_end - left_start - 1);
                    }
                } else if (s[left_end] == '}') {
                    left_start = find_matching_delimiter_backward (s, left_end, '{', '}');
                    if (left_start < 0) { search_pos = slash + 1; continue; }
                    while (left_start > 0 && (s[left_start - 1].isalnum () || s[left_start - 1] == '\\' || s[left_start - 1] == '^' || s[left_start - 1] == '_')) {
                        left_start--;
                    }
                    num_str = s.substring (left_start, left_end - left_start + 1);
                } else {
                    while (left_start > 0 && (s[left_start - 1].isalnum () || s[left_start - 1] == '_' || s[left_start - 1] == '^' || s[left_start - 1] == '\\' || s[left_start - 1] == '.')) {
                        left_start--;
                    }
                    num_str = s.substring (left_start, left_end - left_start + 1);
                }
                if (num_str.strip ().length == 0) { search_pos = slash + 1; continue; }

                int right_start = slash + 1;
                while (right_start < s.length && s[right_start] == ' ') right_start++;
                if (right_start >= s.length) break;

                int right_end = right_start;
                string den_str = "";
                if (s[right_start] == '(') {
                    right_end = find_matching_delimiter (s, right_start, '(', ')');
                    if (right_end < 0) { search_pos = slash + 1; continue; }
                    den_str = s.substring (right_start + 1, right_end - right_start - 1);
                } else {
                    while (right_end < s.length && (s[right_end].isalnum () || s[right_end] == '_' || s[right_end] == '^' || s[right_end] == '\\' || s[right_end] == '.' || s[right_end] == '{' || s[right_end] == '}' || s[right_end] == '(')) {
                        if (s[right_end] == '(') {
                            int sub_close = find_matching_delimiter (s, right_end, '(', ')');
                            if (sub_close > right_end) { right_end = sub_close + 1; break; }
                        }
                        right_end++;
                    }
                    right_end--;
                    den_str = s.substring (right_start, right_end - right_start + 1);
                }
                if (den_str.strip ().length == 0) { search_pos = slash + 1; continue; }

                string frac = "\\frac{%s}{%s}".printf (natural_math_to_latex (num_str.strip ()), natural_math_to_latex (den_str.strip ()));
                s = s.substring (0, left_start) + frac + s.substring (right_end + 1);
                search_pos = left_start + frac.length;
            }
            return s;
        }

        private static string replace_math_identifiers (string input) {
            string s = input;
            string[,] tokens = {
                { "infinity", "\\infty" }, { "inf", "\\infty" },
                { "alpha", "\\alpha" }, { "beta", "\\beta" }, { "gamma", "\\gamma" },
                { "delta", "\\delta" }, { "epsilon", "\\epsilon" }, { "theta", "\\theta" },
                { "lambda", "\\lambda" }, { "mu", "\\mu" }, { "nu", "\\nu" },
                { "pi", "\\pi" }, { "sigma", "\\sigma" }, { "tau", "\\tau" },
                { "phi", "\\phi" }, { "omega", "\\omega" },
                { "Gamma", "\\Gamma" }, { "Delta", "\\Delta" }, { "Theta", "\\Theta" },
                { "Lambda", "\\Lambda" }, { "Pi", "\\Pi" }, { "Sigma", "\\Sigma" },
                { "Phi", "\\Phi" }, { "Omega", "\\Omega" },
                { "nabla", "\\nabla" }, { "partial", "\\partial" },
                { "sin", "\\sin" }, { "cos", "\\cos" }, { "tan", "\\tan" },
                { "log", "\\log" }, { "ln", "\\ln" }, { "exp", "\\exp" },
                { "softmax", "\\operatorname{softmax}" }
            };
            try {
                if (rx_math_tokens == null || map_math_tokens == null) {
                    map_math_tokens = new GLib.HashTable<string, string> (str_hash, str_equal);
                    var pat = new GLib.StringBuilder ("(?<!\\\\)\\b(");
                    for (int i = 0; i < tokens.length[0]; i++) {
                        if (i > 0) pat.append_c ('|');
                        pat.append (GLib.Regex.escape_string (tokens[i, 0]));
                        map_math_tokens.insert (tokens[i, 0], tokens[i, 1]);
                    }
                    pat.append (")\\b");
                    rx_math_tokens = new GLib.Regex (pat.str);
                }
                s = rx_math_tokens.replace_eval (s, -1, 0, 0, (mi, res) => {
                    string key = mi.fetch (1);
                    res.append (map_math_tokens.lookup (key) ?? key);
                    return false;
                });
            } catch (GLib.RegexError e) {}
            return s;
        }

        public static string natural_chem_to_mhchem (string input) {
            string s = input.strip ();
            s = s.replace ("(v)", " v").replace ("(down)", " v");
            s = s.replace ("(^)", " ^").replace ("(up)", " ^");
            s = s.replace ("h*nu", "h\\nu");
            return s;
        }

        public static string natural_chem_to_latex (string input) {
            string s = input.strip ();
            if (s.length == 0) return "";
            var out_sb = new GLib.StringBuilder ();
            int i = 0;
            int len = s.length;

            while (i < len) {
                if (s[i] == ' ' || s[i] == '\t') {
                    out_sb.append (" ");
                    while (i < len && (s[i] == ' ' || s[i] == '\t')) i++;
                    continue;
                }
                string rem = s.substring (i);
                if (rem.has_prefix ("<=>") || rem.has_prefix ("<-->") || rem.has_prefix ("<->") || rem.has_prefix ("->") || rem.has_prefix ("<-")) {
                    string arrow_type = "->";
                    if (rem.has_prefix ("<-->")) { arrow_type = "<=>"; i += 4; }
                    else if (rem.has_prefix ("<=>")) { arrow_type = "<=>"; i += 3; }
                    else if (rem.has_prefix ("<->")) { arrow_type = "<->"; i += 3; }
                    else if (rem.has_prefix ("->")) { arrow_type = "->"; i += 2; }
                    else { arrow_type = "<-"; i += 2; }

                    string above = "";
                    string below = "";
                    if (i < len && s[i] == '[') {
                        int c1 = find_matching_delimiter (s, i, '[', ']');
                        if (c1 > i) {
                            above = format_arrow_cond (s.substring (i + 1, c1 - i - 1));
                            i = c1 + 1;
                            if (i < len && s[i] == '[') {
                                int c2 = find_matching_delimiter (s, i, '[', ']');
                                if (c2 > i) {
                                    below = format_arrow_cond (s.substring (i + 1, c2 - i - 1));
                                    i = c2 + 1;
                                }
                            }
                        }
                    }

                    if (arrow_type == "<=>") {
                        if (above != "" && below != "") out_sb.append ("\\underset{%s}{\\overset{%s}{\\rightleftharpoons}}".printf (below, above));
                        else if (above != "") out_sb.append ("\\overset{%s}{\\rightleftharpoons}".printf (above));
                        else out_sb.append ("\\rightleftharpoons");
                    } else if (arrow_type == "<->") {
                        out_sb.append ("\\leftrightarrow");
                    } else if (arrow_type == "<-") {
                        out_sb.append ("\\leftarrow");
                    } else {
                        if (above != "" && below != "") out_sb.append ("\\xrightarrow[%s]{%s}".printf (below, above));
                        else if (above != "") out_sb.append ("\\xrightarrow{%s}".printf (above));
                        else out_sb.append ("\\rightarrow");
                    }
                    continue;
                }
                if (s[i] == '(') {
                    int cp = find_matching_delimiter (s, i, '(', ')');
                    if (cp > i) {
                        string inner = s.substring (i + 1, cp - i - 1).strip ();
                        if (inner == "s" || inner == "l" || inner == "g" || inner == "aq") {
                            out_sb.append ("_{\\text{(%s)}}".printf (inner));
                            i = cp + 1;
                            continue;
                        } else if (inner == "v" || inner == "down") {
                            out_sb.append ("\\downarrow");
                            i = cp + 1;
                            continue;
                        } else if (inner == "^" || inner == "up") {
                            out_sb.append ("\\uparrow");
                            i = cp + 1;
                            continue;
                        }
                    }
                }
                if (s[i] == '^') {
                    i++;
                    int c_start = i;
                    while (i < len && (s[i].isdigit () || s[i] == '+' || s[i] == '-')) i++;
                    string charge = s.substring (c_start, i - c_start);
                    if (charge.length > 0) out_sb.append ("^{%s}".printf (charge));
                    continue;
                }
                if (s[i] == '*') { out_sb.append (" \\cdot "); i++; continue; }
                if (s[i].isupper ()) {
                    int el_start = i;
                    i++;
                    while (i < len && s[i].islower ()) i++;
                    out_sb.append ("\\text{%s}".printf (s.substring (el_start, i - el_start)));
                    if (i < len && s[i].isdigit ()) {
                        int d_start = i;
                        while (i < len && s[i].isdigit ()) i++;
                        out_sb.append ("_{%s}".printf (s.substring (d_start, i - d_start)));
                    }
                    continue;
                }
                if (s[i] == ')') {
                    out_sb.append (")");
                    i++;
                    if (i < len && s[i].isdigit ()) {
                        int d_start = i;
                        while (i < len && s[i].isdigit ()) i++;
                        out_sb.append ("_{%s}".printf (s.substring (d_start, i - d_start)));
                    }
                    continue;
                }
                out_sb.append_c (s[i]);
                i++;
            }
            return out_sb.str.strip ();
        }

        private static string format_arrow_cond (string cond) {
            string c = cond.strip ().replace ("$", "");
            if (c == "Delta" || c == "heat") return "\\Delta";
            if (c == "h*nu" || c == "h\\nu" || c == "light") return "h\\nu";
            if (c.contains ("_") || c.contains ("^") || c.contains ("\\")) return c;
            return "\\text{%s}".printf (c);
        }

        public static string natural_chem_to_markdown (string input, bool use_unicode) {
            string s = input.strip ();
            if (s.length == 0) return "";
            var sb = new GLib.StringBuilder ();
            int i = 0;
            int len = s.length;
            while (i < len) {
                string rem = s.substring (i);
                if (rem.has_prefix ("<=>") || rem.has_prefix ("<-->")) {
                    i += rem.has_prefix ("<-->") ? 4 : 3;
                    sb.append (" ⇌ ");
                    continue;
                }
                if (rem.has_prefix ("<->")) { i += 3; sb.append (" ↔ "); continue; }
                if (rem.has_prefix ("->")) { i += 2; sb.append (" → "); continue; }
                if (rem.has_prefix ("<-")) { i += 2; sb.append (" ← "); continue; }
                if (s[i] == '^') {
                    i++;
                    int cs = i;
                    while (i < len && (s[i].isdigit () || s[i] == '+' || s[i] == '-')) i++;
                    string chg = s.substring (cs, i - cs);
                    if (chg.length > 0) sb.append (use_unicode ? to_unicode_sup (chg) : "^%s^".printf (chg));
                    continue;
                }
                if (s[i].isupper ()) {
                    int es = i; i++;
                    while (i < len && s[i].islower ()) i++;
                    sb.append (s.substring (es, i - es));
                    if (i < len && s[i].isdigit ()) {
                        int ds = i;
                        while (i < len && s[i].isdigit ()) i++;
                        string d = s.substring (ds, i - ds);
                        sb.append (use_unicode ? to_unicode_sub (d) : "~%s~".printf (d));
                    }
                    continue;
                }
                sb.append_c (s[i]);
                i++;
            }
            return sb.str.strip ();
        }

        public static string natural_math_to_markdown (string input, bool use_unicode) {
            string s = input.strip ()
                .replace ("+-", "±").replace ("!=", "≠").replace ("<=", "≤")
                .replace (">=", "≥").replace ("~=", "≈").replace ("<=>", "⇔")
                .replace ("=>", "⇒").replace ("->", "→").replace ("*", "·")
                .replace ("sqrt(", "√(");
            try {
                if (rx_greek_unicode == null || map_greek_unicode == null) {
                    string[,] g = {
                        { "infinity", "∞" }, { "inf", "∞" }, { "alpha", "α" }, { "beta", "β" },
                        { "gamma", "γ" }, { "delta", "δ" }, { "theta", "θ" }, { "lambda", "λ" },
                        { "mu", "μ" }, { "pi", "π" }, { "sigma", "σ" }, { "omega", "ω" },
                        { "Delta", "Δ" }, { "Sigma", "Σ" }, { "Omega", "Ω" }, { "nabla", "∇" },
                        { "partial", "∂" }, { "int", "∫" }, { "sum", "∑" }
                    };
                    map_greek_unicode = new GLib.HashTable<string, string> (str_hash, str_equal);
                    var pat = new GLib.StringBuilder ("\\b(");
                    for (int k = 0; k < g.length[0]; k++) {
                        if (k > 0) pat.append_c ('|');
                        pat.append (GLib.Regex.escape_string (g[k, 0]));
                        map_greek_unicode.insert (g[k, 0], g[k, 1]);
                    }
                    pat.append (")\\b");
                    rx_greek_unicode = new GLib.Regex (pat.str);
                }
                s = rx_greek_unicode.replace_eval (s, -1, 0, 0, (mi, res) => {
                    string key = mi.fetch (1);
                    res.append (map_greek_unicode.lookup (key) ?? key);
                    return false;
                });
                if (rx_exp_grp == null) rx_exp_grp = new GLib.Regex ("\\^\\(([^\\)]+)\\)");
                s = rx_exp_grp.replace_eval (s, -1, 0, 0, (mi, res) => {
                    string v = mi.fetch (1);
                    res.append (use_unicode ? to_unicode_sup (v) : "^%s^".printf (v));
                    return false;
                });
                if (rx_sub_grp == null) rx_sub_grp = new GLib.Regex ("_\\(([^\\)]+)\\)");
                s = rx_sub_grp.replace_eval (s, -1, 0, 0, (mi, res) => {
                    string v = mi.fetch (1);
                    res.append (use_unicode ? to_unicode_sub (v) : "~%s~".printf (v));
                    return false;
                });
                if (rx_exp_simple == null) rx_exp_simple = new GLib.Regex ("\\^([+-]?[a-zA-Z0-9]+)");
                s = rx_exp_simple.replace_eval (s, -1, 0, 0, (mi, res) => {
                    string v = mi.fetch (1);
                    res.append (use_unicode ? to_unicode_sup (v) : "^%s^".printf (v));
                    return false;
                });
                if (rx_sub_simple == null) rx_sub_simple = new GLib.Regex ("_([a-zA-Z0-9]+)");
                s = rx_sub_simple.replace_eval (s, -1, 0, 0, (mi, res) => {
                    string v = mi.fetch (1);
                    res.append (use_unicode ? to_unicode_sub (v) : "~%s~".printf (v));
                    return false;
                });
            } catch (GLib.RegexError e) {}
            return s;
        }

        private static string to_unicode_sub (string s) {
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < s.length; i++) {
                switch (s[i]) {
                    case '0': sb.append ("₀"); break; case '1': sb.append ("₁"); break;
                    case '2': sb.append ("₂"); break; case '3': sb.append ("₃"); break;
                    case '4': sb.append ("₄"); break; case '5': sb.append ("₅"); break;
                    case '6': sb.append ("₆"); break; case '7': sb.append ("₇"); break;
                    case '8': sb.append ("₈"); break; case '9': sb.append ("₉"); break;
                    case '+': sb.append ("₊"); break; case '-': sb.append ("₋"); break;
                    case 'i': sb.append ("ᵢ"); break; case 'n': sb.append ("ₙ"); break;
                    default: sb.append_c (s[i]); break;
                }
            }
            return sb.str;
        }

        private static string to_unicode_sup (string s) {
            var sb = new GLib.StringBuilder ();
            for (int i = 0; i < s.length; i++) {
                switch (s[i]) {
                    case '0': sb.append ("⁰"); break; case '1': sb.append ("¹"); break;
                    case '2': sb.append ("²"); break; case '3': sb.append ("³"); break;
                    case '4': sb.append ("⁴"); break; case '5': sb.append ("⁵"); break;
                    case '6': sb.append ("⁶"); break; case '7': sb.append ("⁷"); break;
                    case '8': sb.append ("⁸"); break; case '9': sb.append ("⁹"); break;
                    case '+': sb.append ("⁺"); break; case '-': sb.append ("⁻"); break;
                    case 'i': sb.append ("ⁱ"); break; case 'n': sb.append ("ⁿ"); break;
                    default: sb.append_c (s[i]); break;
                }
            }
            return sb.str;
        }

        public static string render_latex_to_html (string latex_or_natural, bool display_block = false) {
            string s = strip_outer_delimiters (latex_or_natural)
                .replace ("\\begin{equation}", "").replace ("\\end{equation}", "").strip ();
            if (s.length == 0) return "";

            int ce_idx = s.index_of ("\\ce{");
            while (ce_idx >= 0) {
                int ob = ce_idx + 3;
                int cb = find_matching_delimiter (s, ob, '{', '}');
                if (cb < 0) break;
                string conv = natural_chem_to_latex (s.substring (ob + 1, cb - ob - 1));
                s = s.substring (0, ce_idx) + conv + s.substring (cb + 1);
                ce_idx = s.index_of ("\\ce{");
            }

            s = s.replace ("<", "&lt;").replace (">", "&gt;");
            s = render_matrix_envs_html (s);
            s = render_two_brace_html (s, "\\frac", "<span class=\"math-frac\"><span class=\"math-num\">", "</span><span class=\"math-den\">", "</span></span>");
            s = render_two_brace_html (s, "\\binom", "<span class=\"math-binom\">(<span class=\"math-frac\"><span class=\"math-num\" style=\"border-bottom:none;\">", "</span><span class=\"math-den\">", "</span></span>)</span>");
            s = render_two_brace_html (s, "\\overset", "<span class=\"chem-arrow-stack\"><span class=\"chem-cond-above\">", "</span><span class=\"chem-arrow-main\">", "</span></span>");
            s = render_two_brace_html (s, "\\underset", "<span class=\"chem-arrow-stack\"><span class=\"chem-cond-below\">", "</span><span class=\"chem-arrow-main\">", "</span></span>");
            s = render_xrightarrow_html (s);
            s = render_sqrt_html (s);
            s = render_one_brace_html (s, "\\text", "<span class=\"math-text\">", "</span>");
            s = render_one_brace_html (s, "\\mathrm", "<span class=\"math-text\">", "</span>");
            s = render_one_brace_html (s, "\\operatorname", "<span class=\"math-func\">", "</span>");
            s = render_one_brace_html (s, "\\bar", "<span style=\"text-decoration: overline;\">", "</span>");
            s = render_one_brace_html (s, "\\hat", "", "&#770;");
            s = render_one_brace_html (s, "\\vec", "", "&#8407;");
            s = render_one_brace_html (s, "^", "<sup>", "</sup>");
            s = render_one_brace_html (s, "_", "<sub>", "</sub>");

            try {
                if (cached_rem_sup_rx == null) cached_rem_sup_rx = new GLib.Regex ("\\^([a-zA-Z0-9+-])");
                s = cached_rem_sup_rx.replace (s, -1, 0, "<sup>\\1</sup>");
                if (cached_rem_sub_rx == null) cached_rem_sub_rx = new GLib.Regex ("_([a-zA-Z0-9+-])");
                s = cached_rem_sub_rx.replace (s, -1, 0, "<sub>\\1</sub>");
                if (cached_latex_cmd_rx == null) cached_latex_cmd_rx = new GLib.Regex ("\\\\([A-Za-z]+|[,|\\(\\)\\[\\]])");
                var tbl = get_html_sym_table ();
                s = cached_latex_cmd_rx.replace_eval (s, -1, 0, 0, (mi, res) => {
                    string full = mi.fetch (0);
                    res.append (tbl.has_key (full) ? tbl.get (full) : full);
                    return false;
                });
            } catch (GLib.RegexError e) {}

            return display_block ? "<div class=\"math-display-card\">%s</div>".printf (s) : "<span class=\"math-inline\">%s</span>".printf (s);
        }

        private static Gee.HashMap<string, string> get_html_sym_table () {
            if (cached_html_sym_table != null) return cached_html_sym_table;
            string[,] m = {
                { "\\rightleftharpoons", "⇌" }, { "\\leftrightarrow", "↔" }, { "\\iff", "⟺" },
                { "\\implies", "⟹" }, { "\\Rightarrow", "⇒" }, { "\\rightarrow", "→" },
                { "\\leftarrow", "←" }, { "\\downarrow", "↓" }, { "\\uparrow", "↑" },
                { "\\to", "→" }, { "\\pm", "±" }, { "\\mp", "∓" }, { "\\times", "×" },
                { "\\cdot", "·" }, { "\\neq", "≠" }, { "\\leq", "≤" }, { "\\geq", "≥" },
                { "\\approx", "≈" }, { "\\equiv", "≡" }, { "\\infty", "∞" }, { "\\nabla", "∇" },
                { "\\partial", "∂" }, { "\\int", "<span class=\"math-big-op\">∫</span>" },
                { "\\sum", "<span class=\"math-big-op\">∑</span>" },
                { "\\prod", "<span class=\"math-big-op\">∏</span>" },
                { "\\lim", "<span class=\"math-func\">lim</span>" },
                { "\\sin", "<span class=\"math-func\">sin</span>" },
                { "\\cos", "<span class=\"math-func\">cos</span>" },
                { "\\tan", "<span class=\"math-func\">tan</span>" },
                { "\\log", "<span class=\"math-func\">log</span>" },
                { "\\ln", "<span class=\"math-func\">ln</span>" },
                { "\\exp", "<span class=\"math-func\">exp</span>" },
                { "\\alpha", "α" }, { "\\beta", "β" }, { "\\gamma", "γ" }, { "\\delta", "δ" },
                { "\\theta", "θ" }, { "\\lambda", "λ" }, { "\\mu", "μ" }, { "\\nu", "ν" },
                { "\\pi", "π" }, { "\\sigma", "σ" }, { "\\tau", "τ" }, { "\\phi", "ϕ" },
                { "\\omega", "ω" }, { "\\Gamma", "Γ" }, { "\\Delta", "Δ" }, { "\\Theta", "Θ" },
                { "\\Lambda", "Λ" }, { "\\Pi", "Π" }, { "\\Sigma", "Σ" }, { "\\Phi", "Φ" },
                { "\\Omega", "Ω" }, { "\\left|", "|" }, { "\\right|", "|" },
                { "\\left(", "(" }, { "\\right)", ")" }, { "\\left[", "[" }, { "\\right]", "]" }
            };
            var tbl = new Gee.HashMap<string, string> ();
            for (int i = 0; i < m.length[0]; i++) tbl.set (m[i, 0], m[i, 1]);
            cached_html_sym_table = tbl;
            return tbl;
        }

        private static string render_matrix_envs_html (string input) {
            string s = input;
            foreach (string env in new string[] { "pmatrix", "bmatrix", "matrix" }) {
                string start_tag = "\\begin{%s}".printf (env);
                string end_tag = "\\end{%s}".printf (env);
                int idx = s.index_of (start_tag);
                while (idx >= 0) {
                    int end_idx = s.index_of (end_tag, idx);
                    if (end_idx < 0) break;
                    string inner = s.substring (idx + start_tag.length, end_idx - idx - start_tag.length).strip ();
                    var tbl = new GLib.StringBuilder ("<span class=\"math-matrix-wrap\"><span class=\"math-matrix-delim\">[</span><table class=\"math-matrix\">");
                    foreach (string r in inner.split ("\\\\")) {
                        if (r.strip () == "") continue;
                        tbl.append ("<tr>");
                        foreach (string c in r.split ("&")) tbl.append_printf ("<td>%s</td>", render_latex_to_html (c.strip ()));
                        tbl.append ("</tr>");
                    }
                    tbl.append ("</table><span class=\"math-matrix-delim\">]</span></span>");
                    s = s.substring (0, idx) + tbl.str + s.substring (end_idx + end_tag.length);
                    idx = s.index_of (start_tag);
                }
            }
            return s;
        }

        private static string render_two_brace_html (string input, string cmd, string o, string m, string c) {
            string s = input;
            string tok = cmd + "{";
            int idx = s.index_of (tok);
            while (idx >= 0) {
                int b1o = idx + cmd.length;
                int b1c = find_matching_delimiter (s, b1o, '{', '}');
                if (b1c < 0 || b1c + 1 >= s.length || s[b1c + 1] != '{') break;
                int b2o = b1c + 1;
                int b2c = find_matching_delimiter (s, b2o, '{', '}');
                if (b2c < 0) break;
                string a1 = render_latex_to_html (s.substring (b1o + 1, b1c - b1o - 1));
                string a2 = render_latex_to_html (s.substring (b2o + 1, b2c - b2o - 1));
                s = s.substring (0, idx) + o + a1 + m + a2 + c + s.substring (b2c + 1);
                idx = s.index_of (tok);
            }
            return s;
        }

        private static string render_one_brace_html (string input, string cmd, string o, string c) {
            string s = input;
            string tok = cmd + "{";
            int idx = s.index_of (tok);
            while (idx >= 0) {
                int bo = idx + cmd.length;
                int bc = find_matching_delimiter (s, bo, '{', '}');
                if (bc < 0) break;
                string a = render_latex_to_html (s.substring (bo + 1, bc - bo - 1));
                s = s.substring (0, idx) + o + a + c + s.substring (bc + 1);
                idx = s.index_of (tok);
            }
            return s;
        }

        private static string render_xrightarrow_html (string input) {
            string s = input;
            int idx = s.index_of ("\\xrightarrow");
            while (idx >= 0) {
                int pos = idx + 12;
                string below = "";
                if (pos < s.length && s[pos] == '[') {
                    int c_br = find_matching_delimiter (s, pos, '[', ']');
                    if (c_br > pos) {
                        below = render_latex_to_html (s.substring (pos + 1, c_br - pos - 1));
                        pos = c_br + 1;
                    }
                }
                if (pos < s.length && s[pos] == '{') {
                    int cb = find_matching_delimiter (s, pos, '{', '}');
                    if (cb > pos) {
                        string above = render_latex_to_html (s.substring (pos + 1, cb - pos - 1));
                        string html = "<span class=\"chem-arrow-stack\"><span class=\"chem-cond-above\">%s</span><span class=\"chem-arrow-main\">⟶</span>".printf (above);
                        if (below != "") html += "<span class=\"chem-cond-below\">%s</span>".printf (below);
                        html += "</span>";
                        s = s.substring (0, idx) + html + s.substring (cb + 1);
                        idx = s.index_of ("\\xrightarrow");
                        continue;
                    }
                }
                break;
            }
            return s;
        }

        private static string render_sqrt_html (string input) {
            string s = input;
            int idx = s.index_of ("\\sqrt");
            while (idx >= 0) {
                int pos = idx + 5;
                string ridx = "";
                if (pos < s.length && s[pos] == '[') {
                    int c_br = find_matching_delimiter (s, pos, '[', ']');
                    if (c_br > pos) {
                        ridx = render_latex_to_html (s.substring (pos + 1, c_br - pos - 1));
                        pos = c_br + 1;
                    }
                }
                if (pos < s.length && s[pos] == '{') {
                    int cb = find_matching_delimiter (s, pos, '{', '}');
                    if (cb > pos) {
                        string inner = render_latex_to_html (s.substring (pos + 1, cb - pos - 1));
                        string sup = ridx != "" ? "<sup class=\"math-root-idx\">%s</sup>".printf (ridx) : "";
                        s = s.substring (0, idx) + "%s<span class=\"math-sqrt\">√<span class=\"math-radicand\">%s</span></span>".printf (sup, inner) + s.substring (cb + 1);
                        idx = s.index_of ("\\sqrt");
                        continue;
                    }
                }
                break;
            }
            return s;
        }

        public static string get_css () {
            return """
  .math-display-card { margin: 12px 0; padding: 14px 20px; border-radius: 8px; background: rgba(53,132,228,0.07); border-left: 3px solid #3584e4; text-align: center; font-family: 'STIX Two Math', 'Cambria Math', 'Latin Modern Math', serif; font-size: 1.2em; }
  .math-inline { font-family: 'STIX Two Math', 'Cambria Math', 'Latin Modern Math', serif; font-size: 1.05em; }
  .math-frac { display: inline-flex; flex-direction: column; vertical-align: middle; text-align: center; padding: 0 4px; font-size: 0.92em; }
  .math-num { border-bottom: 1.5px solid currentColor; padding: 0 4px 2px 4px; line-height: 1.1; }
  .math-den { padding: 2px 4px 0 4px; line-height: 1.1; }
  .math-sqrt { display: inline-flex; align-items: center; vertical-align: middle; }
  .math-radicand { border-top: 1.5px solid currentColor; padding: 1px 3px 0 2px; margin-left: 1px; }
  .math-root-idx { font-size: 0.65em; margin-right: -2px; vertical-align: super; }
  .math-big-op { font-size: 1.35em; vertical-align: middle; padding: 0 2px; }
  .math-func { font-style: normal; font-weight: 500; padding-right: 2px; }
  .math-text { font-family: system-ui, sans-serif; font-style: normal; }
  .chem-arrow-stack { display: inline-flex; flex-direction: column; align-items: center; vertical-align: middle; margin: 0 6px; line-height: 1.0; }
  .chem-cond-above, .chem-cond-below { font-size: 0.72em; font-family: system-ui, sans-serif; opacity: 0.88; padding: 0 4px; }
  .chem-arrow-main { font-size: 1.25em; line-height: 0.9; }
  .math-matrix-wrap { display: inline-flex; align-items: center; vertical-align: middle; margin: 0 4px; }
  .math-matrix-delim { font-size: 1.8em; font-weight: 300; line-height: 1; }
  .math-matrix { border-collapse: collapse; display: inline-table; vertical-align: middle; }
  .math-matrix td { padding: 2px 8px; text-align: center; }
""";
        }

        private static int find_matching_delimiter (string s, int open_idx, char o, char c) {
            int depth = 0;
            for (int i = open_idx; i < s.length; i++) {
                if (s[i] == o) depth++;
                else if (s[i] == c) { depth--; if (depth == 0) return i; }
            }
            return -1;
        }

        private static int find_matching_delimiter_backward (string s, int close_idx, char o, char c) {
            int depth = 0;
            for (int i = close_idx; i >= 0; i--) {
                if (s[i] == c) depth++;
                else if (s[i] == o) { depth--; if (depth == 0) return i; }
            }
            return -1;
        }

        private static int find_top_level_comma (string s) {
            int depth = 0;
            for (int i = 0; i < s.length; i++) {
                if (s[i] == '(' || s[i] == '[' || s[i] == '{') depth++;
                else if (s[i] == ')' || s[i] == ']' || s[i] == '}') depth--;
                else if (s[i] == ',' && depth == 0) return i;
            }
            return -1;
        }
    }

    /**
     * Interactive Math & Chemical Reaction Studio dialog for Belfalas presentations.
     */
    public class MathChemEditorDialog : Adw.Dialog {

        public signal void insert_equation (string latex_source);
        public signal void insert_markdown (string block_source);

        private Adw.ToastOverlay toast_overlay;
        private Adw.ViewStack palette_stack;
        private Adw.ComboRow mode_row;
        private Adw.ComboRow format_row;
        private Adw.ComboRow preset_row;
        private Gtk.Label detected_badge_label;
        private Gtk.TextView natural_input_view;
        private Gtk.TextView output_code_view;
        private WebKit.WebView preview_web_view;
        private Gee.ArrayList<MathChemPreset> presets;
        private bool updating_programmatically = false;

        public MathChemEditorDialog (string? initial_input = null, bool start_in_chemistry = false) {
            Object (
                title: "Math & Chemical Reaction Studio",
                content_width: 820,
                content_height: 720
            );

            this.presets = MathChemEngine.get_presets ();
            build_ui (start_in_chemistry ? MathChemMode.CHEMISTRY : MathChemMode.AUTO, initial_input);
        }

        private void build_ui (MathChemMode initial_mode, string? initial_input) {
            toast_overlay = new Adw.ToastOverlay ();
            var toolbar_view = new Adw.ToolbarView ();
            var header_bar = new Adw.HeaderBar ();

            detected_badge_label = new Gtk.Label ("Auto: Math") {
                css_classes = { "caption", "pill" },
                margin_start = 6
            };
            header_bar.pack_start (detected_badge_label);

            var switcher = new Adw.ViewSwitcher () {
                policy = Adw.ViewSwitcherPolicy.WIDE
            };
            header_bar.title_widget = switcher;

            var btn_copy = new Gtk.Button.from_icon_name ("edit-copy-symbolic") {
                tooltip_text = "Copy Output to Clipboard"
            };
            btn_copy.clicked.connect (on_copy_clicked);
            header_bar.pack_end (btn_copy);

            toolbar_view.add_top_bar (header_bar);

            var main_scroll = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                vexpand = true,
                hexpand = true
            };

            var clamp = new Adw.Clamp () {
                maximum_size = 780,
                margin_top = 12,
                margin_bottom = 12,
                margin_start = 16,
                margin_end = 16
            };

            var content_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 14);

            // Tabbed Snippet Palettes (Math / Chemistry mhchem / Physics & ML)
            palette_stack = new Adw.ViewStack ();
            palette_stack.add_titled_with_icon (build_math_palette_card (), "math", "Mathematics", "accessories-calculator-symbolic");
            palette_stack.add_titled_with_icon (build_chem_palette_card (), "chem", "Chemistry (mhchem)", "applications-science-symbolic");
            palette_stack.add_titled_with_icon (build_templates_palette_card (), "templates", "Physics & ML", "view-statistics-symbolic");
            switcher.stack = palette_stack;
            if (initial_mode == MathChemMode.CHEMISTRY) {
                palette_stack.visible_child_name = "chem";
            }
            content_box.append (palette_stack);

            // Config Group
            var config_group = new Adw.PreferencesGroup () {
                title = "Notation Mode & Target Format"
            };

            mode_row = new Adw.ComboRow () {
                title = "Input Mode",
                model = new Gtk.StringList ({
                    "Auto-Detect (Math or Chemistry)",
                    "Mathematics (Algebra, Calculus, Matrices)",
                    "Chemistry (mhchem Formulas & Reactions)"
                })
            };
            mode_row.selected = (initial_mode == MathChemMode.CHEMISTRY) ? 2u : 0u;
            mode_row.notify["selected"].connect (() => {
                if (mode_row.selected == 2 && format_row.selected == 0) {
                    format_row.selected = 2;
                }
                refresh_conversion ();
            });
            config_group.add (mode_row);

            format_row = new Adw.ComboRow () {
                title = "Target Format",
                model = new Gtk.StringList ({
                    "LaTeX Display Block ($$ ... $$)",
                    "LaTeX Inline ($ ... $)",
                    "LaTeX Chemistry ($$\\ce{ ... }$$)",
                    "LaTeX Numbered Equation (\\begin{equation})",
                    "Markdown Sub/Superscript (~sub~ / ^sup^)",
                    "Markdown Unicode Scientific (H₂O / x²)"
                }),
                selected = (initial_mode == MathChemMode.CHEMISTRY) ? 2u : 0u
            };
            format_row.notify["selected"].connect (refresh_conversion);
            config_group.add (format_row);

            var preset_strings = new Gtk.StringList (null);
            preset_strings.append ("— Load Preset Template —");
            foreach (var p in presets) {
                preset_strings.append ("[%s] %s — %s".printf (p.category, p.title, p.description));
            }
            preset_row = new Adw.ComboRow () {
                title = "Scientific Presets",
                model = preset_strings,
                selected = 0
            };
            preset_row.notify["selected"].connect (on_preset_selected);
            config_group.add (preset_row);
            content_box.append (config_group);

            // Natural Input
            var input_header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            input_header.append (new Gtk.Label ("Natural Formula / Reaction Input") {
                css_classes = { "heading" },
                xalign = 0,
                hexpand = true
            });
            var btn_clear = new Gtk.Button.with_label ("Clear") { css_classes = { "flat", "caption" } };
            btn_clear.clicked.connect (() => {
                natural_input_view.buffer.text = "";
                natural_input_view.grab_focus ();
            });
            input_header.append (btn_clear);
            content_box.append (input_header);

            natural_input_view = new Gtk.TextView () {
                wrap_mode = Gtk.WrapMode.WORD_CHAR,
                monospace = true,
                top_margin = 10,
                bottom_margin = 10,
                left_margin = 12,
                right_margin = 12,
                accepts_tab = false
            };
            content_box.append (new Gtk.ScrolledWindow () {
                min_content_height = 76,
                max_content_height = 110,
                child = natural_input_view,
                css_classes = { "card" }
            });

            // Live Visual Preview
            content_box.append (new Gtk.Label ("Live Offline Typeset Preview") {
                css_classes = { "heading" },
                xalign = 0
            });
            preview_web_view = create_safe_webview ();
            preview_web_view.set_size_request (-1, 115);
            content_box.append (new Gtk.Frame (null) {
                child = preview_web_view,
                css_classes = { "card" }
            });

            // Generated Output
            content_box.append (new Gtk.Label ("Generated LaTeX / Markdown Output (Editable)") {
                css_classes = { "heading" },
                xalign = 0
            });
            output_code_view = new Gtk.TextView () {
                wrap_mode = Gtk.WrapMode.WORD_CHAR,
                monospace = true,
                top_margin = 10,
                bottom_margin = 10,
                left_margin = 12,
                right_margin = 12,
                accepts_tab = false
            };
            content_box.append (new Gtk.ScrolledWindow () {
                min_content_height = 76,
                max_content_height = 110,
                child = output_code_view,
                css_classes = { "card" }
            });

            clamp.child = content_box;
            main_scroll.child = clamp;
            toolbar_view.content = main_scroll;

            // Bottom Action Bar
            var bottom_bar = new Gtk.ActionBar ();
            var btn_cancel = new Gtk.Button.with_label ("Cancel");
            btn_cancel.clicked.connect (() => close ());
            bottom_bar.pack_start (btn_cancel);

            var btn_insert_eq = new Gtk.Button.with_label ("Insert Equation") {
                css_classes = { "suggested-action" },
                tooltip_text = "Insert LaTeX equation onto the active slide"
            };
            btn_insert_eq.clicked.connect (emit_equation_and_close);
            bottom_bar.pack_end (btn_insert_eq);

            var btn_insert_md = new Gtk.Button.with_label ("Insert Markdown Block") {
                tooltip_text = "Insert formatted Markdown/LaTeX block"
            };
            btn_insert_md.clicked.connect (emit_markdown_and_close);
            bottom_bar.pack_end (btn_insert_md);

            toolbar_view.add_bottom_bar (bottom_bar);
            toast_overlay.child = toolbar_view;
            this.child = toast_overlay;

            natural_input_view.buffer.changed.connect (() => {
                if (!updating_programmatically) refresh_conversion ();
            });
            output_code_view.buffer.changed.connect (() => {
                if (!updating_programmatically) update_visual_preview_from_output ();
            });

            updating_programmatically = true;
            if (initial_input != null && initial_input.strip ().length > 0) {
                natural_input_view.buffer.text = initial_input.strip ();
            } else if (initial_mode == MathChemMode.CHEMISTRY) {
                natural_input_view.buffer.text = "6CO2(g) + 6H2O(l) ->[h*nu][chlorophyll] C6H12O6(aq) + 6O2(g)";
            } else {
                natural_input_view.buffer.text = "(-b +- sqrt(b^2 - 4*a*c)) / (2*a)";
            }
            updating_programmatically = false;
            refresh_conversion ();
        }

        private static WebKit.WebView create_safe_webview () {
            var session = new WebKit.NetworkSession.ephemeral ();
            var settings = new WebKit.Settings ();
            string? disable_dmabuf = GLib.Environment.get_variable ("WEBKIT_DISABLE_DMABUF_RENDERER");
            string? gsk_renderer = GLib.Environment.get_variable ("GSK_RENDERER");
            bool sw = (disable_dmabuf != null && disable_dmabuf != "" && disable_dmabuf != "0") ||
                      (gsk_renderer != null && gsk_renderer.down () == "cairo");
            settings.hardware_acceleration_policy = sw
                ? WebKit.HardwareAccelerationPolicy.NEVER
                : WebKit.HardwareAccelerationPolicy.ALWAYS;
            settings.enable_javascript = false;
            settings.allow_file_access_from_file_urls = false;
            settings.allow_universal_access_from_file_urls = false;

            var wv = (WebKit.WebView) GLib.Object.new (
                typeof (WebKit.WebView),
                "network-session", session,
                "settings", settings
            );
            wv.decide_policy.connect ((decision, dtype) => {
                if (dtype == WebKit.PolicyDecisionType.NAVIGATION_ACTION) {
                    var nav = (WebKit.NavigationPolicyDecision) decision;
                    string? uri = nav.get_navigation_action ().get_request ().get_uri ();
                    if (uri != null && uri != "about:blank") {
                        decision.ignore ();
                        return true;
                    }
                }
                return false;
            });
            return wv;
        }

        private Gtk.Widget build_math_palette_card () {
            var flow = create_palette_flow (8);
            add_palette_button (flow, "\\frac{a}{b}", "frac(a, b)", "Fraction");
            add_palette_button (flow, "\\sum", "sum(i=1, n) x_i", "Summation");
            add_palette_button (flow, "\\int", "int(0, inf) f(x) dx", "Definite integral");
            add_palette_button (flow, "√x", "sqrt(x)", "Square root");
            add_palette_button (flow, "Matrix 2×2", "matrix([a, b], [c, d])", "2x2 Matrix");
            add_palette_button (flow, "lim", "lim(x -> 0) ", "Limit");
            add_palette_button (flow, "∂/∂x", "partial u / partial x", "Partial derivative");
            add_palette_button (flow, "xⁿ", "^(n)", "Superscript");
            add_palette_button (flow, "xᵢ", "_(i)", "Subscript");
            add_palette_button (flow, "α", "alpha", "Greek alpha");
            add_palette_button (flow, "β", "beta", "Greek beta");
            add_palette_button (flow, "θ", "theta", "Greek theta");
            add_palette_button (flow, "λ", "lambda", "Greek lambda");
            add_palette_button (flow, "σ", "sigma", "Greek sigma");
            add_palette_button (flow, "∇", "nabla", "Gradient / Nabla");
            add_palette_button (flow, "±", " +- ", "Plus-minus");
            return wrap_palette_card (flow);
        }

        private Gtk.Widget build_chem_palette_card () {
            var flow = create_palette_flow (8);
            add_palette_button (flow, "\\ce{...}", "\\ce{H2O}", "mhchem expression");
            add_palette_button (flow, "→ Yield", " -> ", "Forward reaction arrow");
            add_palette_button (flow, "⇌ Equil.", " <=> ", "Reversible equilibrium arrow");
            add_palette_button (flow, "→[Δ]", " ->[heat] ", "Reaction with heat");
            add_palette_button (flow, "→[hν]", " ->[h*nu] ", "Photochemical reaction");
            add_palette_button (flow, "(aq)", "(aq)", "Aqueous phase");
            add_palette_button (flow, "(s)", "(s)", "Solid phase");
            add_palette_button (flow, "(l)", "(l)", "Liquid phase");
            add_palette_button (flow, "(g)", "(g)", "Gas phase");
            add_palette_button (flow, "↓ Precip.", "(v)", "Precipitate");
            add_palette_button (flow, "↑ Gas", "(^)", "Gas evolved");
            add_palette_button (flow, "⁺", "^+", "1+ Cation");
            add_palette_button (flow, "⁻", "^-", "1- Anion");
            add_palette_button (flow, "²⁺", "^2+", "2+ Cation");
            add_palette_button (flow, "²⁻", "^2-", "2- Anion");
            add_palette_button (flow, "· Hydrate", " * ", "Hydrate dot");
            return wrap_palette_card (flow);
        }

        private Gtk.Widget build_templates_palette_card () {
            var flow = create_palette_flow (4);
            foreach (var p in presets) {
                if (p.category != "Physics" && p.category != "ML" && p.category != "Math") continue;
                var preset = p;
                var btn = new Gtk.Button.with_label (preset.title) {
                    tooltip_text = preset.description,
                    css_classes = { "flat" }
                };
                btn.clicked.connect (() => {
                    updating_programmatically = true;
                    natural_input_view.buffer.text = preset.natural_input;
                    mode_row.selected = 1;
                    updating_programmatically = false;
                    refresh_conversion ();
                });
                flow.append (btn);
            }
            return wrap_palette_card (flow);
        }

        private static Gtk.FlowBox create_palette_flow (uint max_cols) {
            return new Gtk.FlowBox () {
                selection_mode = Gtk.SelectionMode.NONE,
                max_children_per_line = max_cols,
                min_children_per_line = 3,
                column_spacing = 6,
                row_spacing = 6,
                margin_top = 8,
                margin_bottom = 8,
                margin_start = 8,
                margin_end = 8
            };
        }

        private static Gtk.Widget wrap_palette_card (Gtk.FlowBox flow) {
            var frame = new Gtk.Frame (null) {
                child = flow,
                css_classes = { "card" }
            };
            return frame;
        }

        private void add_palette_button (Gtk.FlowBox flow, string label, string snippet, string tooltip) {
            var btn = new Gtk.Button.with_label (label) {
                tooltip_text = "%s (%s)".printf (tooltip, snippet),
                css_classes = { "flat" }
            };
            btn.clicked.connect (() => {
                var buf = natural_input_view.buffer;
                buf.begin_user_action ();
                buf.insert_at_cursor (snippet, snippet.length);
                buf.end_user_action ();
                natural_input_view.grab_focus ();
            });
            flow.append (btn);
        }

        private void on_preset_selected () {
            uint idx = preset_row.selected;
            if (idx == 0 || idx > presets.size) return;
            var preset = presets[(int) idx - 1];
            updating_programmatically = true;
            natural_input_view.buffer.text = preset.natural_input;
            if (preset.mode == MathChemMode.CHEMISTRY && format_row.selected == 0) {
                format_row.selected = 2;
            } else if (preset.mode == MathChemMode.MATH && format_row.selected == 2) {
                format_row.selected = 0;
            }
            updating_programmatically = false;
            refresh_conversion ();
        }

        private MathChemMode get_selected_mode () {
            switch (mode_row.selected) {
                case 1: return MathChemMode.MATH;
                case 2: return MathChemMode.CHEMISTRY;
                default: return MathChemMode.AUTO;
            }
        }

        private MathChemOutputFormat get_selected_output_format () {
            return (MathChemOutputFormat) format_row.selected.clamp (0, 5);
        }

        private void refresh_conversion () {
            string natural_text = natural_input_view.buffer.text;
            MathChemMode requested = get_selected_mode ();
            MathChemMode effective = (requested == MathChemMode.AUTO)
                ? MathChemEngine.detect_mode (natural_text)
                : requested;

            if (requested == MathChemMode.AUTO) {
                detected_badge_label.label = (effective == MathChemMode.CHEMISTRY) ? "Auto: Chemistry" : "Auto: Math";
            } else {
                detected_badge_label.label = (effective == MathChemMode.CHEMISTRY) ? "Chemistry" : "Mathematics";
            }

            string converted = MathChemEngine.convert (natural_text, requested, get_selected_output_format ());
            updating_programmatically = true;
            output_code_view.buffer.text = converted;
            updating_programmatically = false;

            string preview_latex = (effective == MathChemMode.CHEMISTRY)
                ? MathChemEngine.natural_chem_to_latex (natural_text)
                : MathChemEngine.natural_math_to_latex (natural_text);
            load_preview_html (MathChemEngine.render_latex_to_html (preview_latex, true));
        }

        private void update_visual_preview_from_output () {
            string inner = MathChemEngine.strip_outer_delimiters (output_code_view.buffer.text);
            load_preview_html (MathChemEngine.render_latex_to_html (inner, true));
        }

        private void load_preview_html (string body_markup) {
            bool is_dark = Adw.StyleManager.get_default ().dark;
            string bg = is_dark ? "#1e1e2e" : "#ffffff";
            string fg = is_dark ? "#cdd6f4" : "#1e293b";
            string html = """<!DOCTYPE html>
<html>
<head><meta charset="utf-8"><style>
body { margin: 0; padding: 14px 18px; background-color: %s; color: %s; display: flex; align-items: center; justify-content: center; min-height: 76px; }
%s
</style></head>
<body>%s</body>
</html>""".printf (bg, fg, MathChemEngine.get_css (), body_markup);
            preview_web_view.load_html (html, "about:blank");
        }

        private void on_copy_clicked () {
            var disp = Gdk.Display.get_default ();
            if (disp != null) {
                disp.get_clipboard ().set_text (output_code_view.buffer.text);
                toast_overlay.add_toast (new Adw.Toast ("Copied formula to clipboard"));
            }
        }

        private void emit_equation_and_close () {
            string raw_out = output_code_view.buffer.text.strip ();
            if (raw_out.length == 0) {
                toast_overlay.add_toast (new Adw.Toast ("Enter a formula or reaction first"));
                return;
            }
            string latex = MathChemEngine.strip_outer_delimiters (raw_out);
            if (latex.has_prefix ("\\begin{equation}") && latex.has_suffix ("\\end{equation}") && latex.length >= 30) {
                latex = latex.substring (16, latex.length - 30).strip ();
            }
            insert_equation (latex);
            close ();
        }

        private void emit_markdown_and_close () {
            string out_text = output_code_view.buffer.text.strip ();
            if (out_text.length == 0) {
                toast_overlay.add_toast (new Adw.Toast ("Enter a formula or reaction first"));
                return;
            }
            insert_markdown (out_text);
            close ();
        }
    }
}
