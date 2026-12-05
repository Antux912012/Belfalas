/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Widgets {

    public enum MermaidDiagramKind {
        FLOWCHART,
        SEQUENCE,
        CLASS_DIAGRAM,
        STATE,
        GANTT,
        MINDMAP
    }

    public enum MermaidFlowDirection {
        TOP_DOWN,
        LEFT_RIGHT,
        BOTTOM_TOP,
        RIGHT_LEFT;

        public string to_token () {
            switch (this) {
                case LEFT_RIGHT: return "LR";
                case BOTTOM_TOP: return "BT";
                case RIGHT_LEFT: return "RL";
                default: return "TD";
            }
        }

        public static MermaidFlowDirection from_token (string token) {
            string up = token.strip ().up ();
            if (up == "LR") return LEFT_RIGHT;
            if (up == "BT") return BOTTOM_TOP;
            if (up == "RL") return RIGHT_LEFT;
            return TOP_DOWN;
        }
    }

    public enum MermaidNodeShape {
        RECTANGLE,
        ROUNDED,
        STADIUM,
        DIAMOND,
        DATABASE,
        SUBROUTINE,
        HEXAGON,
        CIRCLE,
        PARALLELOGRAM
    }

    public enum MermaidEdgeStyle {
        SOLID_ARROW,
        DOTTED_ARROW,
        THICK_ARROW,
        SOLID_LINE,
        BIDIRECTIONAL;

        public string to_mermaid_operator () {
            switch (this) {
                case DOTTED_ARROW: return "-.->";
                case THICK_ARROW: return "==>";
                case SOLID_LINE: return "---";
                case BIDIRECTIONAL: return "<-->";
                default: return "-->";
            }
        }
    }

    public enum MermaidNodePalette {
        DEFAULT,
        BLUE,
        GREEN,
        AMBER,
        RED,
        PURPLE,
        TEAL;

        public string get_fill_hex () {
            switch (this) {
                case BLUE: return "#dceafe";
                case GREEN: return "#dcfce7";
                case AMBER: return "#fef3c7";
                case RED: return "#fee2e2";
                case PURPLE: return "#f3e8ff";
                case TEAL: return "#ccfbf1";
                default: return "#f8fafc";
            }
        }

        public string get_stroke_hex () {
            switch (this) {
                case BLUE: return "#3584e4";
                case GREEN: return "#2ec27e";
                case AMBER: return "#e5a50a";
                case RED: return "#e01b24";
                case PURPLE: return "#9141ac";
                case TEAL: return "#2190a4";
                default: return "#64748b";
            }
        }

        public string get_text_hex () {
            switch (this) {
                case BLUE: return "#1e3a8a";
                case GREEN: return "#14532d";
                case AMBER: return "#78350f";
                case RED: return "#7f1d1d";
                case PURPLE: return "#581c87";
                case TEAL: return "#134e4a";
                default: return "#1e293b";
            }
        }
    }

    internal class MermaidNode : GLib.Object {
        public string id { get; set; default = "N1"; }
        public string label { get; set; default = "Step"; }
        public MermaidNodeShape shape { get; set; default = MermaidNodeShape.RECTANGLE; }
        public MermaidNodePalette palette { get; set; default = MermaidNodePalette.DEFAULT; }
        public double x { get; set; default = 160.0; }
        public double y { get; set; default = 120.0; }
        public double width { get; set; default = 150.0; }
        public double height { get; set; default = 54.0; }
        public string parent_id { get; set; default = ""; }

        public MermaidNode (string id, string label, MermaidNodeShape shape = MermaidNodeShape.RECTANGLE, double x = 160.0, double y = 120.0) {
            this.id = sanitize_id (id);
            this.label = label;
            this.shape = shape;
            this.x = x;
            this.y = y;
            update_dimensions_for_label ();
        }

        public void update_dimensions_for_label () {
            int len = this.label.char_count ();
            double base_w = 136.0 + (double) int.max (0, len - 10) * 6.5;
            this.width = double.min (270.0, double.max (124.0, base_w));
            if (this.shape == MermaidNodeShape.DIAMOND) {
                this.width = double.max (156.0, this.width + 22.0);
                this.height = 72.0;
            } else if (this.shape == MermaidNodeShape.CIRCLE) {
                double d = double.max (74.0, double.min (128.0, 66.0 + len * 3.5));
                this.width = d;
                this.height = d;
            } else if (this.shape == MermaidNodeShape.DATABASE) {
                this.height = 64.0;
            } else {
                this.height = 54.0;
            }
        }

        public static string sanitize_id (string raw) {
            var sb = new StringBuilder ();
            for (int i = 0; i < raw.length; i++) {
                char c = raw[i];
                if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_') {
                    sb.append_c (c);
                }
            }
            if (sb.len == 0) return "N1";
            char f = sb.str[0];
            if (f >= '0' && f <= '9') return "N" + sb.str;
            return sb.str;
        }
    }

    internal class MermaidEdge : GLib.Object {
        public string id { get; set; default = "E1"; }
        public string from_id { get; set; default = ""; }
        public string to_id { get; set; default = ""; }
        public string label { get; set; default = ""; }
        public MermaidEdgeStyle style { get; set; default = MermaidEdgeStyle.SOLID_ARROW; }

        public MermaidEdge (string id, string from_id, string to_id, string label = "", MermaidEdgeStyle style = MermaidEdgeStyle.SOLID_ARROW) {
            this.id = id;
            this.from_id = from_id;
            this.to_id = to_id;
            this.label = label;
            this.style = style;
        }
    }

    internal class MermaidPreset : GLib.Object {
        public string title { get; set; }
        public MermaidDiagramKind kind { get; set; }
        public MermaidFlowDirection direction { get; set; }
        public string code { get; set; }

        public MermaidPreset (string title, MermaidDiagramKind kind, MermaidFlowDirection direction, string code) {
            this.title = title;
            this.kind = kind;
            this.direction = direction;
            this.code = code;
        }
    }

    internal class MermaidFlowEngine : GLib.Object {
        public static Gee.ArrayList<MermaidPreset> get_presets () {
            var list = new Gee.ArrayList<MermaidPreset> ();

            list.add (new MermaidPreset (
                "Flowchart: Research Pipeline",
                MermaidDiagramKind.FLOWCHART,
                MermaidFlowDirection.LEFT_RIGHT,
                """flowchart LR
  Obs(["Observation"]) --> Hyp["Formulate Hypothesis"]
  Hyp --> Exp["Run Experiment"]
  Exp --> Data[("Collect Dataset")]
  Data --> Stat{"p < 0.05?"}
  Stat -->|"Significant"| Pub(["Publish Deck"])
  Stat -.->|"Refine"| Hyp

  style Obs fill:#dceafe,stroke:#3584e4,stroke-width:2px,color:#1e3a8a
  style Stat fill:#fef3c7,stroke:#e5a50a,stroke-width:2px,color:#78350f
  style Pub fill:#dcfce7,stroke:#2ec27e,stroke-width:2px,color:#14532d"""
            ));

            list.add (new MermaidPreset (
                "Sequence: Client-API Interaction",
                MermaidDiagramKind.SEQUENCE,
                MermaidFlowDirection.TOP_DOWN,
                """sequenceDiagram
  autonumber
  participant Client as Presenter App
  participant Auth as Token Service
  participant API as Data Endpoint

  Client->>Auth: Request Access Token
  Auth-->>Client: Signed JWT
  Client->>API: Fetch Live Metrics
  API-->>Client: JSON Payload"""
            ));

            list.add (new MermaidPreset (
                "Class: Domain Model Hierarchy",
                MermaidDiagramKind.CLASS_DIAGRAM,
                MermaidFlowDirection.TOP_DOWN,
                """classDiagram
  class Presentation {
    +String title
    +EngineKind engine
    +export_pdf()
  }
  class SlideModel {
    +String background
    +String notes
  }
  class CanvasItem {
    +double x
    +double y
  }
  Presentation "1" --> "*" SlideModel : contains
  SlideModel "1" --> "*" CanvasItem : renders"""
            ));

            list.add (new MermaidPreset (
                "State: Review & Publish Lifecycle",
                MermaidDiagramKind.STATE,
                MermaidFlowDirection.LEFT_RIGHT,
                """stateDiagram-v2
  direction LR
  state "Drafting" as Draft
  state "Peer Review" as Review
  state "Revisions" as Revise
  state "Approved Deck" as Approved

  Draft --> Review : Submit
  Review --> Revise : Changes Requested
  Revise --> Review : Resubmit
  Review --> Approved : Sign Off"""
            ));

            list.add (new MermaidPreset (
                "Gantt / Timeline: Project Milestones",
                MermaidDiagramKind.GANTT,
                MermaidFlowDirection.LEFT_RIGHT,
                """gantt
  title Release Roadmap
  dateFormat  YYYY-MM-DD
  section Research
  Literature & Scoping :done, r1, 2026-01-05, 14d
  Data Collection      :active, r2, 2026-01-20, 21d
  section Delivery
  Draft Presentation   :d1, 2026-02-10, 10d
  Keynote Rehearsal    :d2, after d1, 5d"""
            ));

            list.add (new MermaidPreset (
                "Mindmap: Talk Outline",
                MermaidDiagramKind.MINDMAP,
                MermaidFlowDirection.TOP_DOWN,
                """mindmap
  root((Keynote Architecture))
    Context
      Problem Statement
      Prior Work
    Solution
      Core Design
      Benchmarks
    Impact
      Case Studies
      Next Steps"""
            ));

            return list;
        }

        public static string format_flowchart_node (MermaidNode node) {
            string safe = node.label.replace ("\"", "'").replace ("\n", " ").strip ();
            string id = MermaidNode.sanitize_id (node.id);
            switch (node.shape) {
                case MermaidNodeShape.ROUNDED: return "%s(\"%s\")".printf (id, safe);
                case MermaidNodeShape.STADIUM: return "%s([\"%s\"])".printf (id, safe);
                case MermaidNodeShape.DIAMOND: return "%s{\"%s\"}".printf (id, safe);
                case MermaidNodeShape.DATABASE: return "%s[(\"%s\")]".printf (id, safe);
                case MermaidNodeShape.SUBROUTINE: return "%s[[\"%s\"]]".printf (id, safe);
                case MermaidNodeShape.HEXAGON: return "%s{{\"%s\"}}".printf (id, safe);
                case MermaidNodeShape.CIRCLE: return "%s((\"%s\"))".printf (id, safe);
                case MermaidNodeShape.PARALLELOGRAM: return "%s[/\"%s\"/]".printf (id, safe);
                default: return "%s[\"%s\"]".printf (id, safe);
            }
        }

        public static string generate_mermaid_code (
            MermaidDiagramKind kind,
            MermaidFlowDirection direction,
            Gee.ArrayList<MermaidNode> nodes,
            Gee.ArrayList<MermaidEdge> edges
        ) {
            var sb = new StringBuilder ();
            if (kind == MermaidDiagramKind.SEQUENCE) {
                sb.append ("sequenceDiagram\n  autonumber\n");
                foreach (var n in nodes) {
                    sb.append_printf ("  participant %s as %s\n", MermaidNode.sanitize_id (n.id), n.label.replace ("\n", " "));
                }
                foreach (var e in edges) {
                    string op = (e.style == MermaidEdgeStyle.DOTTED_ARROW) ? "-->>" : "->>";
                    string msg = e.label.strip ().length > 0 ? e.label.strip () : "Message";
                    sb.append_printf ("  %s%s%s: %s\n", MermaidNode.sanitize_id (e.from_id), op, MermaidNode.sanitize_id (e.to_id), msg);
                }
                return sb.str.strip ();
            }
            if (kind == MermaidDiagramKind.STATE) {
                sb.append ("stateDiagram-v2\n");
                sb.append_printf ("  direction %s\n", direction.to_token ());
                foreach (var n in nodes) {
                    sb.append_printf ("  state \"%s\" as %s\n", n.label.replace ("\"", "'"), MermaidNode.sanitize_id (n.id));
                }
                foreach (var e in edges) {
                    string lbl = e.label.strip ();
                    if (lbl.length > 0) sb.append_printf ("  %s --> %s : %s\n", e.from_id, e.to_id, lbl);
                    else sb.append_printf ("  %s --> %s\n", e.from_id, e.to_id);
                }
                return sb.str.strip ();
            }
            if (kind == MermaidDiagramKind.CLASS_DIAGRAM) {
                sb.append ("classDiagram\n");
                foreach (var n in nodes) {
                    sb.append_printf ("  class %s {\n    +%s\n  }\n", MermaidNode.sanitize_id (n.id), n.label);
                }
                foreach (var e in edges) {
                    string lbl = e.label.strip ().length > 0 ? " : " + e.label.strip () : "";
                    sb.append_printf ("  %s --> %s%s\n", e.from_id, e.to_id, lbl);
                }
                return sb.str.strip ();
            }
            if (kind == MermaidDiagramKind.GANTT) {
                sb.append ("gantt\n  title Timeline\n  dateFormat  YYYY-MM-DD\n  section Milestones\n");
                int day = 1;
                foreach (var n in nodes) {
                    sb.append_printf ("  %s :%s, 2026-01-%02d, 7d\n", n.label.replace (":", "-"), MermaidNode.sanitize_id (n.id), day.clamp (1, 28));
                    day += 5;
                }
                return sb.str.strip ();
            }
            if (kind == MermaidDiagramKind.MINDMAP) {
                sb.append ("mindmap\n");
                if (nodes.size == 0) {
                    sb.append ("  root((Topic))\n");
                    return sb.str.strip ();
                }
                sb.append_printf ("  root((%s))\n", nodes[0].label);
                for (int i = 1; i < nodes.size; i++) {
                    sb.append_printf ("    %s\n", nodes[i].label);
                }
                return sb.str.strip ();
            }

            sb.append_printf ("flowchart %s\n", direction.to_token ());
            foreach (var n in nodes) {
                sb.append_printf ("  %s\n", format_flowchart_node (n));
            }
            if (edges.size > 0) {
                sb.append ("\n");
                foreach (var e in edges) {
                    string op = e.style.to_mermaid_operator ();
                    string lbl = e.label.strip ();
                    if (lbl.length > 0) {
                        sb.append_printf ("  %s %s|\"%s\"| %s\n", e.from_id, op, lbl.replace ("\"", "'"), e.to_id);
                    } else {
                        sb.append_printf ("  %s %s %s\n", e.from_id, op, e.to_id);
                    }
                }
            }
            foreach (var n in nodes) {
                if (n.palette != MermaidNodePalette.DEFAULT) {
                    sb.append_printf ("\n  style %s fill:%s,stroke:%s,stroke-width:2px,color:%s",
                        n.id, n.palette.get_fill_hex (), n.palette.get_stroke_hex (), n.palette.get_text_hex ());
                }
            }
            return sb.str.strip ();
        }

        public static void parse_mermaid_code (
            string input_text,
            out MermaidDiagramKind kind,
            out MermaidFlowDirection direction,
            out Gee.ArrayList<MermaidNode> nodes,
            out Gee.ArrayList<MermaidEdge> edges
        ) {
            kind = MermaidDiagramKind.FLOWCHART;
            direction = MermaidFlowDirection.TOP_DOWN;
            nodes = new Gee.ArrayList<MermaidNode> ();
            edges = new Gee.ArrayList<MermaidEdge> ();

            var node_map = new Gee.HashMap<string, MermaidNode> ();
            bool header_parsed = false;
            int edge_seq = 1;
            int node_seq = 1;
            var indent_spaces = new Gee.ArrayList<int> ();
            var indent_ids = new Gee.ArrayList<string> ();

            foreach (string raw_line in input_text.split ("\n")) {
                string trimmed = raw_line.strip ();
                if (trimmed.length == 0 || trimmed.has_prefix ("```") || trimmed.has_prefix ("%%")) continue;

                if (!header_parsed) {
                    string lower = trimmed.down ();
                    if (lower.has_prefix ("flowchart") || lower.has_prefix ("graph")) {
                        kind = MermaidDiagramKind.FLOWCHART;
                        string[] parts = trimmed.split (" ");
                        if (parts.length >= 2) direction = MermaidFlowDirection.from_token (parts[1]);
                        header_parsed = true;
                        continue;
                    } else if (lower.has_prefix ("sequencediagram")) {
                        kind = MermaidDiagramKind.SEQUENCE;
                        header_parsed = true;
                        continue;
                    } else if (lower.has_prefix ("classdiagram")) {
                        kind = MermaidDiagramKind.CLASS_DIAGRAM;
                        header_parsed = true;
                        continue;
                    } else if (lower.has_prefix ("statediagram")) {
                        kind = MermaidDiagramKind.STATE;
                        header_parsed = true;
                        continue;
                    } else if (lower.has_prefix ("gantt")) {
                        kind = MermaidDiagramKind.GANTT;
                        header_parsed = true;
                        continue;
                    } else if (lower.has_prefix ("mindmap")) {
                        kind = MermaidDiagramKind.MINDMAP;
                        header_parsed = true;
                        continue;
                    }
                }

                if (kind == MermaidDiagramKind.GANTT) {
                    string lower = trimmed.down ();
                    if (lower.has_prefix ("title ") || lower.has_prefix ("dateformat") || lower.has_prefix ("section ")) continue;
                    int colon = trimmed.index_of (":");
                    if (colon > 0) {
                        string task_name = trimmed.substring (0, colon).strip ();
                        var n = new MermaidNode ("T%d".printf (node_seq++), task_name, MermaidNodeShape.ROUNDED);
                        n.palette = MermaidNodePalette.BLUE;
                        if (nodes.size > 0) {
                            edges.add (new MermaidEdge ("E%d".printf (edge_seq++), nodes[nodes.size - 1].id, n.id));
                        }
                        nodes.add (n);
                        node_map.set (n.id, n);
                    }
                    continue;
                }

                if (kind == MermaidDiagramKind.MINDMAP) {
                    int ind = 0;
                    for (int i = 0; i < raw_line.length; i++) {
                        if (raw_line[i] == ' ') ind++;
                        else if (raw_line[i] == '\t') ind += 2;
                        else break;
                    }
                    string lbl = trimmed.replace ("root((", "").replace ("))", "").replace ("(", "").replace (")", "").strip ();
                    var m_node = new MermaidNode ("M%d".printf (node_seq++), lbl, nodes.size == 0 ? MermaidNodeShape.CIRCLE : MermaidNodeShape.ROUNDED);
                    while (indent_spaces.size > 0 && indent_spaces[indent_spaces.size - 1] >= ind) {
                        indent_spaces.remove_at (indent_spaces.size - 1);
                        indent_ids.remove_at (indent_ids.size - 1);
                    }
                    if (indent_ids.size > 0) {
                        m_node.parent_id = indent_ids[indent_ids.size - 1];
                        edges.add (new MermaidEdge ("E%d".printf (edge_seq++), m_node.parent_id, m_node.id));
                    } else {
                        m_node.palette = MermaidNodePalette.BLUE;
                    }
                    indent_spaces.add (ind);
                    indent_ids.add (m_node.id);
                    nodes.add (m_node);
                    node_map.set (m_node.id, m_node);
                    continue;
                }

                if (kind == MermaidDiagramKind.SEQUENCE) {
                    if (trimmed.down () == "autonumber") continue;
                    if (trimmed.has_prefix ("participant ") || trimmed.has_prefix ("actor ")) {
                        string rest = trimmed.substring (trimmed.index_of (" ") + 1).strip ();
                        int as_idx = rest.index_of (" as ");
                        string pid = MermaidNode.sanitize_id (as_idx > 0 ? rest.substring (0, as_idx).strip () : rest);
                        string plbl = as_idx > 0 ? rest.substring (as_idx + 4).strip () : pid;
                        if (!node_map.has_key (pid)) {
                            var pn = new MermaidNode (pid, plbl);
                            nodes.add (pn);
                            node_map.set (pid, pn);
                        }
                        continue;
                    }
                    if (trimmed.contains ("->>") || trimmed.contains ("-->>") || trimmed.contains ("->")) {
                        string op = trimmed.contains ("-->>") ? "-->>" : (trimmed.contains ("->>") ? "->>" : "->");
                        int pos = trimmed.index_of (op);
                        string lhs = MermaidNode.sanitize_id (trimmed.substring (0, pos).strip ());
                        string rest = trimmed.substring (pos + op.length).strip ();
                        int cp = rest.index_of (":");
                        string rhs = MermaidNode.sanitize_id (cp >= 0 ? rest.substring (0, cp).strip () : rest);
                        string msg = cp >= 0 ? rest.substring (cp + 1).strip () : "";
                        ensure_node (lhs, nodes, node_map);
                        ensure_node (rhs, nodes, node_map);
                        edges.add (new MermaidEdge ("E%d".printf (edge_seq++), lhs, rhs, msg,
                            op == "-->>" ? MermaidEdgeStyle.DOTTED_ARROW : MermaidEdgeStyle.SOLID_ARROW));
                    }
                    continue;
                }

                if (kind == MermaidDiagramKind.CLASS_DIAGRAM) {
                    if (trimmed.has_prefix ("class ")) {
                        string cname = trimmed.substring (6).replace ("{", "").strip ();
                        string cid = MermaidNode.sanitize_id (cname);
                        ensure_node (cid, nodes, node_map);
                        continue;
                    }
                    if (trimmed == "}" || trimmed.has_prefix ("+") || trimmed.has_prefix ("-")) continue;
                }

                if (trimmed.has_prefix ("direction ")) {
                    direction = MermaidFlowDirection.from_token (trimmed.substring (10));
                    continue;
                }
                if (trimmed.has_prefix ("style ")) {
                    parse_style_line (trimmed, node_map);
                    continue;
                }
                if (trimmed.has_prefix ("state ")) {
                    int as_idx = trimmed.index_of (" as ");
                    if (as_idx > 6) {
                        string lbl = unquote (trimmed.substring (6, as_idx - 6).strip ());
                        string id = MermaidNode.sanitize_id (trimmed.substring (as_idx + 4).strip ());
                        if (node_map.has_key (id)) node_map.get (id).label = lbl;
                        else {
                            var n = new MermaidNode (id, lbl, MermaidNodeShape.ROUNDED);
                            nodes.add (n);
                            node_map.set (id, n);
                        }
                    }
                    continue;
                }

                string[] arrow_ops = { "<-->", "-.->", "==>", "-->", "---" };
                string? matched_op = null;
                int arrow_pos = -1;
                foreach (string op in arrow_ops) {
                    int idx = trimmed.index_of (op);
                    if (idx > 0) { matched_op = op; arrow_pos = idx; break; }
                }
                if (matched_op != null && arrow_pos > 0) {
                    string lhs = trimmed.substring (0, arrow_pos).strip ();
                    string rhs = trimmed.substring (arrow_pos + matched_op.length).strip ();
                    string elbl = "";
                    if (rhs.has_prefix ("|")) {
                        int sp = rhs.index_of ("|", 1);
                        if (sp > 0) {
                            elbl = unquote (rhs.substring (1, sp - 1).strip ());
                            rhs = rhs.substring (sp + 1).strip ();
                        }
                    } else if (rhs.contains (":")) {
                        int cp = rhs.index_of (":");
                        elbl = rhs.substring (cp + 1).strip ();
                        rhs = rhs.substring (0, cp).strip ();
                    }
                    var sn = parse_flowchart_node (lhs, nodes, node_map);
                    var dn = parse_flowchart_node (rhs, nodes, node_map);
                    var st = MermaidEdgeStyle.SOLID_ARROW;
                    if (matched_op == "-.->") st = MermaidEdgeStyle.DOTTED_ARROW;
                    else if (matched_op == "==>") st = MermaidEdgeStyle.THICK_ARROW;
                    else if (matched_op == "---") st = MermaidEdgeStyle.SOLID_LINE;
                    else if (matched_op == "<-->") st = MermaidEdgeStyle.BIDIRECTIONAL;
                    edges.add (new MermaidEdge ("E%d".printf (edge_seq++), sn.id, dn.id, elbl, st));
                } else {
                    parse_flowchart_node (trimmed, nodes, node_map);
                }
            }

            auto_layout (kind, direction, nodes, edges);
        }

        public static void auto_layout (
            MermaidDiagramKind kind,
            MermaidFlowDirection direction,
            Gee.ArrayList<MermaidNode> nodes,
            Gee.ArrayList<MermaidEdge> edges,
            double canvas_w = 720.0,
            double canvas_h = 480.0
        ) {
            if (nodes.size == 0) return;
            foreach (var n in nodes) n.update_dimensions_for_label ();

            if (kind == MermaidDiagramKind.SEQUENCE) {
                for (int i = 0; i < nodes.size; i++) {
                    nodes[i].x = 120.0 + i * 190.0;
                    nodes[i].y = 80.0;
                }
                return;
            }
            if (kind == MermaidDiagramKind.GANTT) {
                for (int i = 0; i < nodes.size; i++) {
                    nodes[i].x = 180.0 + i * 110.0;
                    nodes[i].y = 85.0 + i * 74.0;
                }
                return;
            }

            var rank_map = new Gee.HashMap<string, int> ();
            foreach (var n in nodes) rank_map.set (n.id, 0);
            for (int iter = 0; iter < nodes.size; iter++) {
                bool changed = false;
                foreach (var e in edges) {
                    if (e.from_id == e.to_id) continue;
                    int rf = rank_map.has_key (e.from_id) ? rank_map.get (e.from_id) : 0;
                    int rt = rank_map.has_key (e.to_id) ? rank_map.get (e.to_id) : 0;
                    if (rt <= rf) {
                        rank_map.set (e.to_id, int.min (nodes.size, rf + 1));
                        changed = true;
                    }
                }
                if (!changed) break;
            }

            int max_rank = 0;
            var layers = new Gee.HashMap<int, Gee.ArrayList<MermaidNode>> ();
            foreach (var n in nodes) {
                int r = rank_map.get (n.id);
                if (r > max_rank) max_rank = r;
                if (!layers.has_key (r)) layers.set (r, new Gee.ArrayList<MermaidNode> ());
                layers.get (r).add (n);
            }

            bool horiz = (direction == MermaidFlowDirection.LEFT_RIGHT || direction == MermaidFlowDirection.RIGHT_LEFT);
            bool rev = (direction == MermaidFlowDirection.BOTTOM_TOP || direction == MermaidFlowDirection.RIGHT_LEFT);
            double lstep = horiz ? 215.0 : 115.0;
            double sstep = horiz ? 110.0 : 200.0;

            for (int r = 0; r <= max_rank; r++) {
                if (!layers.has_key (r)) continue;
                var lnodes = layers.get (r);
                int er = rev ? (max_rank - r) : r;
                for (int i = 0; i < lnodes.size; i++) {
                    double off = ((double) i - (double) (lnodes.size - 1) / 2.0) * sstep;
                    if (horiz) {
                        lnodes[i].x = 130.0 + er * lstep;
                        lnodes[i].y = double.max (75.0, canvas_h / 2.0 + off);
                    } else {
                        lnodes[i].x = double.max (120.0, canvas_w / 2.0 + off);
                        lnodes[i].y = 85.0 + er * lstep;
                    }
                }
            }
        }

        public static string export_to_svg (
            Gee.ArrayList<MermaidNode> nodes,
            Gee.ArrayList<MermaidEdge> edges,
            MermaidDiagramKind kind = MermaidDiagramKind.FLOWCHART
        ) {
            double max_x = 760.0;
            double max_y = 480.0;
            foreach (var n in nodes) {
                if (n.x + n.width / 2.0 + 60.0 > max_x) max_x = n.x + n.width / 2.0 + 60.0;
                if (n.y + n.height / 2.0 + 60.0 > max_y) max_y = n.y + n.height / 2.0 + 60.0;
            }
            if (kind == MermaidDiagramKind.SEQUENCE) {
                max_y = double.max (max_y, 175.0 + edges.size * 48.0);
            }

            var sb = new StringBuilder ();
            sb.append ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
            sb.append_printf ("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">\n",
                (int) max_x, (int) max_y, (int) max_x, (int) max_y);
            sb.append ("  <defs><marker id=\"arrow\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"#475569\"/></marker></defs>\n");

            var lookup = new Gee.HashMap<string, MermaidNode> ();
            foreach (var n in nodes) lookup.set (n.id, n);

            foreach (var n in nodes) {
                double rx = n.x - n.width / 2.0;
                double ry = n.y - n.height / 2.0;
                string fill = n.palette.get_fill_hex ();
                string stroke = n.palette.get_stroke_hex ();
                string tc = n.palette.get_text_hex ();
                int corner = (n.shape == MermaidNodeShape.STADIUM) ? 26 : ((n.shape == MermaidNodeShape.ROUNDED) ? 12 : 6);
                if (n.shape == MermaidNodeShape.CIRCLE) {
                    sb.append_printf ("  <circle cx=\"%d\" cy=\"%d\" r=\"%d\" fill=\"%s\" stroke=\"%s\" stroke-width=\"2\"/>\n",
                        (int) n.x, (int) n.y, (int) (n.width / 2.0), fill, stroke);
                } else if (n.shape == MermaidNodeShape.DIAMOND) {
                    int cx = (int) n.x, cy = (int) n.y, hw = (int) (n.width / 2.0), hh = (int) (n.height / 2.0);
                    sb.append_printf ("  <polygon points=\"%d,%d %d,%d %d,%d %d,%d\" fill=\"%s\" stroke=\"%s\" stroke-width=\"2\"/>\n",
                        cx, cy - hh, cx + hw, cy, cx, cy + hh, cx - hw, cy, fill, stroke);
                } else {
                    sb.append_printf ("  <rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" rx=\"%d\" fill=\"%s\" stroke=\"%s\" stroke-width=\"2\"/>\n",
                        (int) rx, (int) ry, (int) n.width, (int) n.height, corner, fill, stroke);
                }
                sb.append_printf ("  <text x=\"%d\" y=\"%d\" font-family=\"Inter, Cantarell, sans-serif\" font-size=\"13\" font-weight=\"600\" fill=\"%s\" text-anchor=\"middle\">%s</text>\n",
                    (int) n.x, (int) n.y + 4, tc, Markup.escape_text (n.label));
            }

            foreach (var e in edges) {
                if (!lookup.has_key (e.from_id) || !lookup.has_key (e.to_id)) continue;
                var src = lookup.get (e.from_id);
                var dst = lookup.get (e.to_id);
                double dx = dst.x - src.x, dy = dst.y - src.y;
                double dist = Math.sqrt (dx * dx + dy * dy);
                if (dist < 1.0) continue;
                double sx_off = Math.fabs (dx) > 0.001 ? (src.width / 2.0) / Math.fabs (dx / dist) : 1e9;
                double sy_off = Math.fabs (dy) > 0.001 ? (src.height / 2.0) / Math.fabs (dy / dist) : 1e9;
                double s_t = Math.fmin (sx_off, sy_off);
                double dx_off = Math.fabs (dx) > 0.001 ? (dst.width / 2.0 + 4.0) / Math.fabs (dx / dist) : 1e9;
                double dy_off = Math.fabs (dy) > 0.001 ? (dst.height / 2.0 + 4.0) / Math.fabs (dy / dist) : 1e9;
                double d_t = Math.fmin (dx_off, dy_off);
                int x1 = (int) (src.x + (dx / dist) * s_t), y1 = (int) (src.y + (dy / dist) * s_t);
                int x2 = (int) (dst.x - (dx / dist) * d_t), y2 = (int) (dst.y - (dy / dist) * d_t);
                string dash = (e.style == MermaidEdgeStyle.DOTTED_ARROW) ? " stroke-dasharray=\"6,4\"" : "";
                string marker = (e.style == MermaidEdgeStyle.SOLID_LINE) ? "" : " marker-end=\"url(#arrow)\"";
                sb.append_printf ("  <line x1=\"%d\" y1=\"%d\" x2=\"%d\" y2=\"%d\" stroke=\"#475569\" stroke-width=\"2\"%s%s/>\n",
                    x1, y1, x2, y2, dash, marker);
                if (e.label.strip ().length > 0) {
                    sb.append_printf ("  <text x=\"%d\" y=\"%d\" font-family=\"Inter, Cantarell, sans-serif\" font-size=\"11\" fill=\"#334155\" text-anchor=\"middle\">%s</text>\n",
                        (x1 + x2) / 2, (y1 + y2) / 2 - 6, Markup.escape_text (e.label.strip ()));
                }
            }
            sb.append ("</svg>\n");
            return sb.str;
        }

        private static string unquote (string s) {
            string t = s.strip ();
            if (t.length >= 2 && ((t.has_prefix ("\"") && t.has_suffix ("\"")) || (t.has_prefix ("'") && t.has_suffix ("'")))) {
                return t.substring (1, t.length - 2);
            }
            return t;
        }

        private static void ensure_node (string id, Gee.ArrayList<MermaidNode> nodes, Gee.HashMap<string, MermaidNode> map) {
            if (!map.has_key (id)) {
                var n = new MermaidNode (id, id);
                nodes.add (n);
                map.set (id, n);
            }
        }

        private static MermaidNode parse_flowchart_node (string expr, Gee.ArrayList<MermaidNode> nodes, Gee.HashMap<string, MermaidNode> map) {
            string t = expr.strip ();
            string id = t, lbl = t;
            MermaidNodeShape shape = MermaidNodeShape.RECTANGLE;
            bool explicit_shape = false;

            if (t.contains ("([") && t.has_suffix ("])")) {
                int i = t.index_of ("(["); id = t.substring (0, i); lbl = unquote (t.substring (i + 2, t.length - i - 4)); shape = MermaidNodeShape.STADIUM; explicit_shape = true;
            } else if (t.contains ("[(") && t.has_suffix (")]")) {
                int i = t.index_of ("[("); id = t.substring (0, i); lbl = unquote (t.substring (i + 2, t.length - i - 4)); shape = MermaidNodeShape.DATABASE; explicit_shape = true;
            } else if (t.contains ("[[") && t.has_suffix ("]]")) {
                int i = t.index_of ("[["); id = t.substring (0, i); lbl = unquote (t.substring (i + 2, t.length - i - 4)); shape = MermaidNodeShape.SUBROUTINE; explicit_shape = true;
            } else if (t.contains ("{{") && t.has_suffix ("}}")) {
                int i = t.index_of ("{{"); id = t.substring (0, i); lbl = unquote (t.substring (i + 2, t.length - i - 4)); shape = MermaidNodeShape.HEXAGON; explicit_shape = true;
            } else if (t.contains ("((") && t.has_suffix ("))")) {
                int i = t.index_of ("(("); id = t.substring (0, i); lbl = unquote (t.substring (i + 2, t.length - i - 4)); shape = MermaidNodeShape.CIRCLE; explicit_shape = true;
            } else if (t.contains ("[/") && t.has_suffix ("/]")) {
                int i = t.index_of ("[/"); id = t.substring (0, i); lbl = unquote (t.substring (i + 2, t.length - i - 4)); shape = MermaidNodeShape.PARALLELOGRAM; explicit_shape = true;
            } else if (t.contains ("{") && t.has_suffix ("}")) {
                int i = t.index_of ("{"); id = t.substring (0, i); lbl = unquote (t.substring (i + 1, t.length - i - 2)); shape = MermaidNodeShape.DIAMOND; explicit_shape = true;
            } else if (t.contains ("[") && t.has_suffix ("]")) {
                int i = t.index_of ("["); id = t.substring (0, i); lbl = unquote (t.substring (i + 1, t.length - i - 2)); shape = MermaidNodeShape.RECTANGLE; explicit_shape = true;
            } else if (t.contains ("(") && t.has_suffix (")")) {
                int i = t.index_of ("("); id = t.substring (0, i); lbl = unquote (t.substring (i + 1, t.length - i - 2)); shape = MermaidNodeShape.ROUNDED; explicit_shape = true;
            }

            id = MermaidNode.sanitize_id (id);
            if (map.has_key (id)) {
                var ex = map.get (id);
                if (explicit_shape) { ex.label = lbl; ex.shape = shape; ex.update_dimensions_for_label (); }
                return ex;
            }
            var created = new MermaidNode (id, lbl, shape);
            nodes.add (created);
            map.set (id, created);
            return created;
        }

        private static void parse_style_line (string trimmed, Gee.HashMap<string, MermaidNode> map) {
            string[] parts = trimmed.split (" ");
            if (parts.length < 3) return;
            string id = MermaidNode.sanitize_id (parts[1]);
            if (!map.has_key (id)) return;
            var n = map.get (id);
            string rules = parts[2].down ();
            if (rules.contains ("#3584e4") || rules.contains ("#dceafe")) n.palette = MermaidNodePalette.BLUE;
            else if (rules.contains ("#2ec27e") || rules.contains ("#dcfce7")) n.palette = MermaidNodePalette.GREEN;
            else if (rules.contains ("#e5a50a") || rules.contains ("#fef3c7")) n.palette = MermaidNodePalette.AMBER;
            else if (rules.contains ("#e01b24") || rules.contains ("#fee2e2")) n.palette = MermaidNodePalette.RED;
            else if (rules.contains ("#9141ac") || rules.contains ("#f3e8ff")) n.palette = MermaidNodePalette.PURPLE;
            else if (rules.contains ("#2190a4") || rules.contains ("#ccfbf1")) n.palette = MermaidNodePalette.TEAL;
        }
    }

    /**
     * Visual Flow & Mermaid Studio dialog for Belfalas.
     * Combines an interactive Cairo diagram canvas, live SVG WebKit preview,
     * quick templates (Flowchart, Sequence, Class, State, Gantt/Timeline),
     * and a GtkSource.View Mermaid source editor.
     */
    public class MermaidFlowStudioDialog : Adw.Dialog {

        public signal void insert_mermaid (string mermaid_source);
        public signal void export_svg_requested (string svg_or_source);

        private Adw.ToastOverlay toast_overlay;
        private Adw.ViewStack workspace_stack;
        private Gtk.DropDown kind_dropdown;
        private Gtk.DropDown direction_dropdown;
        private Gtk.DropDown preset_dropdown;
        private Gtk.ToggleButton connect_mode_btn;
        private Gtk.DrawingArea canvas;
        private WebKit.WebView svg_preview_view;
        private Gtk.Label canvas_status_label;
        private Gtk.Stack inspector_stack;
        private Gtk.Entry node_label_entry;
        private Gtk.DropDown node_shape_dropdown;
        private Gtk.Entry edge_label_entry;
        private Gtk.DropDown edge_style_dropdown;
        private GtkSource.View code_view;
        private GtkSource.Buffer code_buffer;

        private MermaidDiagramKind current_kind = MermaidDiagramKind.FLOWCHART;
        private MermaidFlowDirection current_direction = MermaidFlowDirection.LEFT_RIGHT;
        private Gee.ArrayList<MermaidNode> nodes = new Gee.ArrayList<MermaidNode> ();
        private Gee.ArrayList<MermaidEdge> edges = new Gee.ArrayList<MermaidEdge> ();
        private Gee.ArrayList<MermaidPreset> presets;

        private MermaidNode? selected_node = null;
        private MermaidEdge? selected_edge = null;
        private MermaidNode? hovered_node = null;
        private MermaidNode? connect_source = null;
        private bool is_dragging_node = false;
        private bool is_dragging_wire = false;
        private double drag_start_x = 0.0;
        private double drag_start_y = 0.0;
        private double node_orig_x = 0.0;
        private double node_orig_y = 0.0;
        private double wire_x = 0.0;
        private double wire_y = 0.0;
        private int next_node_seq = 1;
        private int next_edge_seq = 1;
        private bool syncing_ui = false;

        public MermaidFlowStudioDialog (string? initial_mermaid = null) {
            Object (
                title: "Visual Flow & Mermaid Studio",
                content_width: 1120,
                content_height: 760
            );
            this.presets = MermaidFlowEngine.get_presets ();
            build_ui ();

            if (initial_mermaid != null && initial_mermaid.strip ().length > 0) {
                load_from_mermaid_code (initial_mermaid);
            } else if (presets.size > 0) {
                load_from_mermaid_code (presets[0].code);
            }
        }

        private void build_ui () {
            toast_overlay = new Adw.ToastOverlay ();
            var toolbar_view = new Adw.ToolbarView ();

            var header_bar = new Adw.HeaderBar ();
            var switcher = new Adw.ViewSwitcher () { policy = Adw.ViewSwitcherPolicy.WIDE };
            header_bar.title_widget = switcher;

            var btn_autolayout = new Gtk.Button.with_label ("Auto-Layout") {
                tooltip_text = "Automatically arrange nodes"
            };
            btn_autolayout.clicked.connect (() => {
                MermaidFlowEngine.auto_layout (current_kind, current_direction, nodes, edges);
                refresh_mermaid_and_svg ();
                canvas.queue_draw ();
            });
            header_bar.pack_end (btn_autolayout);

            var btn_copy = new Gtk.Button.from_icon_name ("edit-copy-symbolic") {
                tooltip_text = "Copy Mermaid Code"
            };
            btn_copy.clicked.connect (() => {
                var disp = Gdk.Display.get_default ();
                if (disp != null) {
                    disp.get_clipboard ().set_text (code_buffer.text);
                    toast_overlay.add_toast (new Adw.Toast ("Copied Mermaid source to clipboard"));
                }
            });
            header_bar.pack_end (btn_copy);
            toolbar_view.add_top_bar (header_bar);

            // Config / Quick Templates Bar
            var top_bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                margin_start = 12, margin_end = 12, margin_top = 6, margin_bottom = 6
            };
            top_bar.add_css_class ("toolbar");

            top_bar.append (new Gtk.Label ("Kind:") { css_classes = { "caption", "dim-label" } });
            kind_dropdown = new Gtk.DropDown (new Gtk.StringList ({
                "Flowchart", "Sequence", "Class", "State", "Gantt / Timeline", "Mindmap"
            }), null);
            kind_dropdown.notify["selected"].connect (() => {
                if (syncing_ui) return;
                current_kind = (MermaidDiagramKind) kind_dropdown.selected;
                MermaidFlowEngine.auto_layout (current_kind, current_direction, nodes, edges);
                refresh_mermaid_and_svg ();
                canvas.queue_draw ();
            });
            top_bar.append (kind_dropdown);

            top_bar.append (new Gtk.Label ("Direction:") { css_classes = { "caption", "dim-label" } });
            direction_dropdown = new Gtk.DropDown (new Gtk.StringList ({
                "Top → Down (TD)", "Left → Right (LR)", "Bottom → Top (BT)", "Right → Left (RL)"
            }), null);
            direction_dropdown.notify["selected"].connect (() => {
                if (syncing_ui) return;
                current_direction = (MermaidFlowDirection) direction_dropdown.selected;
                MermaidFlowEngine.auto_layout (current_kind, current_direction, nodes, edges);
                refresh_mermaid_and_svg ();
                canvas.queue_draw ();
            });
            top_bar.append (direction_dropdown);

            var preset_list = new Gtk.StringList (null);
            preset_list.append ("— Quick Templates —");
            foreach (var p in presets) preset_list.append (p.title);
            preset_dropdown = new Gtk.DropDown (preset_list, null) { hexpand = true };
            preset_dropdown.notify["selected"].connect (() => {
                uint idx = preset_dropdown.selected;
                if (idx == 0 || idx > presets.size) return;
                load_from_mermaid_code (presets[(int) idx - 1].code);
                toast_overlay.add_toast (new Adw.Toast ("Loaded template: " + presets[(int) idx - 1].title));
            });
            top_bar.append (preset_dropdown);
            toolbar_view.add_top_bar (top_bar);

            // Split Workspace
            var paned = new Gtk.Paned (Gtk.Orientation.HORIZONTAL) {
                position = 680,
                wide_handle = true,
                hexpand = true,
                vexpand = true
            };

            // Left: ViewStack (Visual Canvas + SVG Preview)
            workspace_stack = new Adw.ViewStack () { hexpand = true, vexpand = true };
            switcher.stack = workspace_stack;

            var canvas_page = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            var palette_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                margin_start = 8, margin_end = 8, margin_top = 8, margin_bottom = 8,
                width_request = 142
            };
            palette_box.add_css_class ("mermaid-palette-sidebar");
            palette_box.append (new Gtk.Label ("ADD NODES") { css_classes = { "caption", "dim-label", "heading" }, xalign = 0 });
            palette_box.append (make_shape_btn ("Process [ ]", MermaidNodeShape.RECTANGLE));
            palette_box.append (make_shape_btn ("Decision { }", MermaidNodeShape.DIAMOND));
            palette_box.append (make_shape_btn ("Terminal ([ ])", MermaidNodeShape.STADIUM));
            palette_box.append (make_shape_btn ("Rounded ( )", MermaidNodeShape.ROUNDED));
            palette_box.append (make_shape_btn ("Database [( )]", MermaidNodeShape.DATABASE));
            palette_box.append (make_shape_btn ("Circle (( ))", MermaidNodeShape.CIRCLE));

            palette_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) { margin_top = 6, margin_bottom = 6 });
            connect_mode_btn = new Gtk.ToggleButton.with_label ("↗ Connect") {
                css_classes = { "flat", "mermaid-palette-btn" }
            };
            connect_mode_btn.toggled.connect (() => {
                connect_source = null;
                update_status ();
                canvas.queue_draw ();
            });
            palette_box.append (connect_mode_btn);

            var btn_del = new Gtk.Button.with_label ("Delete Selected") {
                css_classes = { "flat", "destructive-action" }
            };
            btn_del.clicked.connect (delete_selected);
            palette_box.append (btn_del);
            canvas_page.append (palette_box);
            canvas_page.append (new Gtk.Separator (Gtk.Orientation.VERTICAL));

            var canvas_overlay = new Gtk.Overlay () { hexpand = true, vexpand = true };
            canvas = new Gtk.DrawingArea () { hexpand = true, vexpand = true, focusable = true };
            canvas.set_draw_func (draw_canvas);
            setup_canvas_controllers ();
            canvas_overlay.set_child (canvas);

            canvas_status_label = new Gtk.Label ("Drag nodes • Drag port handles (○) to connect") {
                css_classes = { "pill-indicator", "caption" },
                halign = Gtk.Align.START,
                valign = Gtk.Align.END,
                margin_start = 10,
                margin_bottom = 10
            };
            canvas_overlay.add_overlay (canvas_status_label);
            canvas_page.append (canvas_overlay);

            workspace_stack.add_titled_with_icon (canvas_page, "canvas", "Visual Canvas", "applications-graphics-symbolic");

            svg_preview_view = create_safe_webview ();
            workspace_stack.add_titled_with_icon (svg_preview_view, "svg", "SVG Preview", "image-x-generic-symbolic");
            paned.set_start_child (workspace_stack);

            // Right: Inspector + GtkSource.View Editor
            var right_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 10) {
                margin_start = 12, margin_end = 12, margin_top = 10, margin_bottom = 10,
                width_request = 360
            };

            inspector_stack = new Gtk.Stack ();
            inspector_stack.add_named (build_node_inspector (), "node");
            inspector_stack.add_named (build_edge_inspector (), "edge");
            inspector_stack.add_named (new Gtk.Label ("Click a node or connector on the canvas to edit properties.") {
                css_classes = { "caption", "dim-label" }, wrap = true, xalign = 0
            }, "none");
            right_box.append (inspector_stack);

            var code_hdr = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            code_hdr.append (new Gtk.Label ("Mermaid Source (GtkSourceView)") {
                css_classes = { "caption", "heading" }, xalign = 0, hexpand = true
            });
            var btn_sync = new Gtk.Button.with_label ("Sync → Canvas") { css_classes = { "flat", "caption" } };
            btn_sync.clicked.connect (() => {
                load_from_mermaid_code (code_buffer.text);
                toast_overlay.add_toast (new Adw.Toast ("Synced Mermaid code to canvas"));
            });
            code_hdr.append (btn_sync);
            right_box.append (code_hdr);

            code_buffer = new GtkSource.Buffer (null);
            code_buffer.highlight_syntax = true;
            var sm = GtkSource.StyleSchemeManager.get_default ();
            var scheme = Adw.StyleManager.get_default ().dark
                ? (sm.get_scheme ("Adwaita-dark") ?? sm.get_scheme ("classic-dark"))
                : (sm.get_scheme ("Adwaita") ?? sm.get_scheme ("classic"));
            if (scheme != null) code_buffer.style_scheme = scheme;
            code_buffer.changed.connect (() => {
                if (!syncing_ui) refresh_svg_only ();
            });

            code_view = new GtkSource.View.with_buffer (code_buffer) {
                monospace = true,
                show_line_numbers = true,
                wrap_mode = Gtk.WrapMode.NONE,
                top_margin = 8, bottom_margin = 8, left_margin = 8, right_margin = 8
            };
            right_box.append (new Gtk.Frame (null) {
                vexpand = true,
                child = new Gtk.ScrolledWindow () { vexpand = true, min_content_height = 240, child = code_view }
            });

            paned.set_end_child (right_box);
            toolbar_view.set_content (paned);

            // Bottom ActionBar
            var bottom_bar = new Gtk.ActionBar ();
            var btn_cancel = new Gtk.Button.with_label ("Cancel");
            btn_cancel.clicked.connect (() => close ());
            bottom_bar.pack_start (btn_cancel);

            var btn_export_svg = new Gtk.Button.with_label ("Export SVG") {
                tooltip_text = "Export diagram as vector SVG"
            };
            btn_export_svg.clicked.connect (() => {
                string svg = MermaidFlowEngine.export_to_svg (nodes, edges, current_kind);
                export_svg_requested (svg);
            });
            bottom_bar.pack_start (btn_export_svg);

            var btn_insert = new Gtk.Button.with_label ("Insert Mermaid") {
                css_classes = { "suggested-action" },
                tooltip_text = "Insert Mermaid diagram into presentation"
            };
            btn_insert.clicked.connect (() => {
                insert_mermaid (code_buffer.text.strip ());
                close ();
            });
            bottom_bar.pack_end (btn_insert);

            toolbar_view.add_bottom_bar (bottom_bar);
            toast_overlay.set_child (toolbar_view);
            this.set_child (toast_overlay);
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
            var wv = (WebKit.WebView) GLib.Object.new (
                typeof (WebKit.WebView),
                "network-session", session,
                "settings", settings
            );
            wv.decide_policy.connect ((decision, dtype) => {
                if (dtype == WebKit.PolicyDecisionType.NAVIGATION_ACTION) {
                    var nav = (WebKit.NavigationPolicyDecision) decision;
                    string? uri = nav.get_navigation_action ().get_request ().get_uri ();
                    if (uri != null && uri != "about:blank") { decision.ignore (); return true; }
                }
                return false;
            });
            return wv;
        }

        private Gtk.Button make_shape_btn (string label, MermaidNodeShape shape) {
            var b = new Gtk.Button.with_label (label) { css_classes = { "flat", "mermaid-palette-btn" } };
            b.clicked.connect (() => add_node (shape));
            return b;
        }

        private Gtk.Widget build_node_inspector () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                css_classes = { "card" },
                margin_bottom = 4
            };
            var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                margin_start = 10, margin_end = 10, margin_top = 8, margin_bottom = 8
            };
            inner.append (new Gtk.Label ("Selected Node") { css_classes = { "heading" }, xalign = 0 });
            node_label_entry = new Gtk.Entry () { placeholder_text = "Node label…" };
            node_label_entry.changed.connect (() => {
                if (syncing_ui || selected_node == null) return;
                selected_node.label = node_label_entry.text;
                selected_node.update_dimensions_for_label ();
                refresh_mermaid_and_svg ();
                canvas.queue_draw ();
            });
            inner.append (node_label_entry);

            node_shape_dropdown = new Gtk.DropDown (new Gtk.StringList ({
                "Rectangle", "Rounded", "Stadium", "Diamond", "Database", "Subroutine", "Hexagon", "Circle", "Parallelogram"
            }), null);
            node_shape_dropdown.notify["selected"].connect (() => {
                if (syncing_ui || selected_node == null) return;
                selected_node.shape = (MermaidNodeShape) node_shape_dropdown.selected;
                selected_node.update_dimensions_for_label ();
                refresh_mermaid_and_svg ();
                canvas.queue_draw ();
            });
            inner.append (node_shape_dropdown);
            box.append (inner);
            return box;
        }

        private Gtk.Widget build_edge_inspector () {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) { css_classes = { "card" } };
            var inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                margin_start = 10, margin_end = 10, margin_top = 8, margin_bottom = 8
            };
            inner.append (new Gtk.Label ("Selected Connector") { css_classes = { "heading" }, xalign = 0 });
            edge_label_entry = new Gtk.Entry () { placeholder_text = "Connector label…" };
            edge_label_entry.changed.connect (() => {
                if (syncing_ui || selected_edge == null) return;
                selected_edge.label = edge_label_entry.text;
                refresh_mermaid_and_svg ();
                canvas.queue_draw ();
            });
            inner.append (edge_label_entry);

            edge_style_dropdown = new Gtk.DropDown (new Gtk.StringList ({
                "Solid Arrow (-->)", "Dotted Arrow (-.->)", "Thick Arrow (==>)", "Solid Line (---)", "Bidirectional (<-->)"
            }), null);
            edge_style_dropdown.notify["selected"].connect (() => {
                if (syncing_ui || selected_edge == null) return;
                selected_edge.style = (MermaidEdgeStyle) edge_style_dropdown.selected;
                refresh_mermaid_and_svg ();
                canvas.queue_draw ();
            });
            inner.append (edge_style_dropdown);
            box.append (inner);
            return box;
        }

        private void setup_canvas_controllers () {
            var motion = new Gtk.EventControllerMotion ();
            motion.motion.connect ((mx, my) => {
                var prev = hovered_node;
                hovered_node = find_node_at (mx, my);
                if (prev != hovered_node) canvas.queue_draw ();
            });
            canvas.add_controller (motion);

            var click = new Gtk.GestureClick ();
            click.pressed.connect ((n_press, sx, sy) => {
                canvas.grab_focus ();
                var hit = find_node_at (sx, sy);
                if (connect_mode_btn.active && hit != null) {
                    if (connect_source == null) {
                        connect_source = hit;
                        selected_node = hit;
                        selected_edge = null;
                    } else if (connect_source != hit) {
                        edges.add (new MermaidEdge ("E%d".printf (next_edge_seq++), connect_source.id, hit.id));
                        connect_source = null;
                        connect_mode_btn.active = false;
                        refresh_mermaid_and_svg ();
                    }
                    update_inspector ();
                    canvas.queue_draw ();
                    return;
                }
                if (hit != null) {
                    selected_node = hit;
                    selected_edge = null;
                    update_inspector ();
                    canvas.queue_draw ();
                    if (n_press == 2) node_label_entry.grab_focus ();
                    return;
                }
                var he = find_edge_at (sx, sy);
                selected_edge = he;
                selected_node = null;
                update_inspector ();
                canvas.queue_draw ();
            });
            canvas.add_controller (click);

            var drag = new Gtk.GestureDrag ();
            drag.drag_begin.connect ((sx, sy) => {
                drag_start_x = sx;
                drag_start_y = sy;
                var port_owner = find_port_owner_at (sx, sy);
                if (port_owner != null) {
                    is_dragging_wire = true;
                    connect_source = port_owner;
                    selected_node = port_owner;
                    wire_x = sx; wire_y = sy;
                    canvas.queue_draw ();
                    return;
                }
                var hit = find_node_at (sx, sy);
                if (hit != null) {
                    is_dragging_node = true;
                    selected_node = hit;
                    selected_edge = null;
                    node_orig_x = hit.x; node_orig_y = hit.y;
                    update_inspector ();
                }
            });
            drag.drag_update.connect ((ox, oy) => {
                if (is_dragging_node && selected_node != null) {
                    selected_node.x = double.max (60.0, Math.round ((node_orig_x + ox) / 10.0) * 10.0);
                    selected_node.y = double.max (40.0, Math.round ((node_orig_y + oy) / 10.0) * 10.0);
                    canvas.queue_draw ();
                } else if (is_dragging_wire && connect_source != null) {
                    wire_x = drag_start_x + ox;
                    wire_y = drag_start_y + oy;
                    canvas.queue_draw ();
                }
            });
            drag.drag_end.connect ((ox, oy) => {
                if (is_dragging_wire && connect_source != null) {
                    var target = find_node_at (drag_start_x + ox, drag_start_y + oy);
                    if (target != null && target != connect_source) {
                        edges.add (new MermaidEdge ("E%d".printf (next_edge_seq++), connect_source.id, target.id));
                        refresh_mermaid_and_svg ();
                    }
                    connect_source = null;
                }
                is_dragging_node = false;
                is_dragging_wire = false;
                canvas.queue_draw ();
            });
            canvas.add_controller (drag);
        }

        private MermaidNode? find_node_at (double wx, double wy) {
            for (int i = nodes.size - 1; i >= 0; i--) {
                var n = nodes[i];
                if (wx >= n.x - n.width / 2.0 && wx <= n.x + n.width / 2.0 &&
                    wy >= n.y - n.height / 2.0 && wy <= n.y + n.height / 2.0) return n;
            }
            return null;
        }

        private MermaidNode? find_port_owner_at (double wx, double wy) {
            for (int i = nodes.size - 1; i >= 0; i--) {
                var n = nodes[i];
                double[,] ports = {
                    { n.x, n.y - n.height / 2.0 }, { n.x + n.width / 2.0, n.y },
                    { n.x, n.y + n.height / 2.0 }, { n.x - n.width / 2.0, n.y }
                };
                for (int p = 0; p < 4; p++) {
                    double dx = wx - ports[p, 0], dy = wy - ports[p, 1];
                    if (Math.sqrt (dx * dx + dy * dy) <= 9.0) return n;
                }
            }
            return null;
        }

        private MermaidEdge? find_edge_at (double wx, double wy) {
            var map = new Gee.HashMap<string, MermaidNode> ();
            foreach (var n in nodes) map.set (n.id, n);
            foreach (var e in edges) {
                if (!map.has_key (e.from_id) || !map.has_key (e.to_id)) continue;
                var s = map.get (e.from_id), d = map.get (e.to_id);
                double dx = d.x - s.x, dy = d.y - s.y, lsq = dx * dx + dy * dy;
                double t = lsq > 1.0 ? double.min (1.0, double.max (0.0, ((wx - s.x) * dx + (wy - s.y) * dy) / lsq)) : 0.0;
                double px = s.x + t * dx, py = s.y + t * dy;
                if (Math.sqrt ((wx - px) * (wx - px) + (wy - py) * (wy - py)) <= 9.0) return e;
            }
            return null;
        }

        private void add_node (MermaidNodeShape shape) {
            string id = "N%d".printf (next_node_seq++);
            double nx = selected_node != null ? selected_node.x + 190.0 : 200.0 + (nodes.size % 3) * 170.0;
            double ny = selected_node != null ? selected_node.y : 120.0 + (nodes.size / 3) * 100.0;
            var created = new MermaidNode (id, "Step " + next_node_seq.to_string (), shape, nx, ny);
            if (selected_node != null) {
                edges.add (new MermaidEdge ("E%d".printf (next_edge_seq++), selected_node.id, created.id));
            }
            nodes.add (created);
            selected_node = created;
            selected_edge = null;
            update_inspector ();
            refresh_mermaid_and_svg ();
            canvas.queue_draw ();
        }

        private void delete_selected () {
            if (selected_node != null) {
                string tid = selected_node.id;
                nodes.remove (selected_node);
                var rem = new Gee.ArrayList<MermaidEdge> ();
                foreach (var e in edges) if (e.from_id == tid || e.to_id == tid) rem.add (e);
                foreach (var r in rem) edges.remove (r);
                selected_node = null;
            } else if (selected_edge != null) {
                edges.remove (selected_edge);
                selected_edge = null;
            }
            update_inspector ();
            refresh_mermaid_and_svg ();
            canvas.queue_draw ();
        }

        private void update_inspector () {
            syncing_ui = true;
            if (selected_node != null) {
                inspector_stack.visible_child_name = "node";
                node_label_entry.text = selected_node.label;
                node_shape_dropdown.selected = (uint) selected_node.shape;
            } else if (selected_edge != null) {
                inspector_stack.visible_child_name = "edge";
                edge_label_entry.text = selected_edge.label;
                edge_style_dropdown.selected = (uint) selected_edge.style;
            } else {
                inspector_stack.visible_child_name = "none";
            }
            syncing_ui = false;
            update_status ();
        }

        private void update_status () {
            if (connect_mode_btn.active) {
                canvas_status_label.label = (connect_source == null) ? "Click SOURCE node…" : "Click TARGET node…";
            } else {
                canvas_status_label.label = "%d nodes · %d edges".printf (nodes.size, edges.size);
            }
        }

        private void load_from_mermaid_code (string code_text) {
            MermaidDiagramKind k;
            MermaidFlowDirection d;
            Gee.ArrayList<MermaidNode> pn;
            Gee.ArrayList<MermaidEdge> pe;
            MermaidFlowEngine.parse_mermaid_code (code_text, out k, out d, out pn, out pe);
            current_kind = k;
            current_direction = d;
            nodes = pn;
            edges = pe;
            next_node_seq = nodes.size + 1;
            next_edge_seq = edges.size + 1;
            selected_node = nodes.size > 0 ? nodes[0] : null;
            selected_edge = null;

            syncing_ui = true;
            kind_dropdown.selected = (uint) current_kind;
            direction_dropdown.selected = (uint) current_direction;
            code_buffer.text = code_text.strip ();
            syncing_ui = false;

            update_inspector ();
            refresh_svg_only ();
            canvas.queue_draw ();
        }

        private void refresh_mermaid_and_svg () {
            syncing_ui = true;
            code_buffer.text = MermaidFlowEngine.generate_mermaid_code (current_kind, current_direction, nodes, edges);
            syncing_ui = false;
            refresh_svg_only ();
            update_status ();
        }

        private void refresh_svg_only () {
            string svg = MermaidFlowEngine.export_to_svg (nodes, edges, current_kind);
            bool is_dark = Adw.StyleManager.get_default ().dark;
            string bg = is_dark ? "#1e1f26" : "#f8fafc";
            string html = """<!DOCTYPE html>
<html><head><meta charset="utf-8"><style>
body { margin: 0; padding: 16px; background: %s; display: flex; align-items: center; justify-content: center; min-height: 90vh; }
svg { max-width: 100%%; height: auto; }
</style></head><body>%s</body></html>""".printf (bg, svg);
            svg_preview_view.load_html (html, "about:blank");
        }

        private void draw_canvas (Gtk.DrawingArea area, Cairo.Context cr, int width, int height) {
            bool is_dark = Adw.StyleManager.get_default ().dark;
            if (is_dark) cr.set_source_rgb (0.118, 0.125, 0.145);
            else cr.set_source_rgb (0.973, 0.980, 0.988);
            cr.paint ();

            // Dot grid
            cr.set_source_rgba (is_dark ? 1.0 : 0.2, is_dark ? 1.0 : 0.25, is_dark ? 1.0 : 0.33, 0.14);
            for (double gx = 20.0; gx < width; gx += 20.0) {
                for (double gy = 20.0; gy < height; gy += 20.0) {
                    cr.arc (gx, gy, 1.1, 0, 2 * Math.PI);
                    cr.fill ();
                }
            }

            var map = new Gee.HashMap<string, MermaidNode> ();
            foreach (var n in nodes) map.set (n.id, n);

            foreach (var e in edges) {
                if (!map.has_key (e.from_id) || !map.has_key (e.to_id)) continue;
                var s = map.get (e.from_id);
                var d = map.get (e.to_id);
                bool is_sel = (selected_edge == e);
                cr.save ();
                cr.set_source_rgb (is_sel ? 0.208 : 0.45, is_sel ? 0.518 : 0.52, is_sel ? 0.894 : 0.62);
                cr.set_line_width (is_sel ? 2.8 : 2.0);
                if (e.style == MermaidEdgeStyle.DOTTED_ARROW) cr.set_dash ({ 6.0, 4.0 }, 0);
                cr.move_to (s.x, s.y);
                cr.line_to (d.x, d.y);
                cr.stroke ();
                cr.restore ();
            }

            if (is_dragging_wire && connect_source != null) {
                cr.save ();
                cr.set_source_rgba (0.208, 0.518, 0.894, 0.85);
                cr.set_line_width (2.2);
                cr.set_dash ({ 5.0, 4.0 }, 0);
                cr.move_to (connect_source.x, connect_source.y);
                cr.line_to (wire_x, wire_y);
                cr.stroke ();
                cr.restore ();
            }

            foreach (var n in nodes) {
                bool is_sel = (selected_node == n) || (connect_source == n);
                bool is_hov = (hovered_node == n);
                double x = n.x - n.width / 2.0, y = n.y - n.height / 2.0;

                Gdk.RGBA fill = Gdk.RGBA (), stroke = Gdk.RGBA (), tc = Gdk.RGBA ();
                fill.parse (n.palette == MermaidNodePalette.DEFAULT && is_dark ? "#262932" : n.palette.get_fill_hex ());
                stroke.parse (n.palette.get_stroke_hex ());
                tc.parse (n.palette == MermaidNodePalette.DEFAULT && is_dark ? "#f1f5f9" : n.palette.get_text_hex ());

                cr.save ();
                draw_rounded_rect (cr, x, y, n.width, n.height, n.shape == MermaidNodeShape.CIRCLE ? n.width / 2.0 : 8.0);
                cr.set_source_rgb (fill.red, fill.green, fill.blue);
                cr.fill_preserve ();
                cr.set_source_rgb (is_sel ? 0.208 : stroke.red, is_sel ? 0.518 : stroke.green, is_sel ? 0.894 : stroke.blue);
                cr.set_line_width (is_sel ? 2.8 : 1.8);
                cr.stroke ();
                cr.restore ();

                var layout = Pango.cairo_create_layout (cr);
                var desc = new Pango.FontDescription ();
                desc.set_family ("Sans");
                desc.set_weight (Pango.Weight.SEMIBOLD);
                desc.set_size ((int) (10.0 * Pango.SCALE));
                layout.set_font_description (desc);
                layout.set_text (n.label, -1);
                int tw, th;
                layout.get_pixel_size (out tw, out th);
                cr.save ();
                cr.set_source_rgb (tc.red, tc.green, tc.blue);
                cr.move_to (n.x - tw / 2.0, n.y - th / 2.0);
                Pango.cairo_show_layout (cr, layout);
                cr.restore ();

                if (is_sel || is_hov || is_dragging_wire) {
                    double[,] ports = {
                        { n.x, y }, { x + n.width, n.y }, { n.x, y + n.height }, { x, n.y }
                    };
                    for (int p = 0; p < 4; p++) {
                        cr.save ();
                        cr.arc (ports[p, 0], ports[p, 1], 4.8, 0, 2 * Math.PI);
                        cr.set_source_rgb (1.0, 1.0, 1.0);
                        cr.fill_preserve ();
                        cr.set_source_rgb (0.208, 0.518, 0.894);
                        cr.set_line_width (1.8);
                        cr.stroke ();
                        cr.restore ();
                    }
                }
            }
        }

        private static void draw_rounded_rect (Cairo.Context cr, double x, double y, double w, double h, double radius) {
            double r = double.min (radius, double.min (w / 2.0, h / 2.0));
            cr.new_sub_path ();
            cr.arc (x + w - r, y + r, r, -Math.PI / 2.0, 0.0);
            cr.arc (x + w - r, y + h - r, r, 0.0, Math.PI / 2.0);
            cr.arc (x + r, y + h - r, r, Math.PI / 2.0, Math.PI);
            cr.arc (x + r, y + r, r, Math.PI, 3.0 * Math.PI / 2.0);
            cr.close_path ();
        }
    }
}
