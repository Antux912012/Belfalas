/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;
using Belfalas.Engines.Canvas;

namespace Belfalas.Services {
    [CCode (cname = "archive_write_set_format_option")]
    private extern static Archive.Result archive_write_set_format_option (Archive.Write a, string? m, string o, string? v);

    public errordomain OfficeInteropError {
        INVALID_ARCHIVE,
        UNSUPPORTED_FORMAT,
        TOOL_MISSING
    }

    public class OfficeInteropService : GLib.Object {
        private const size_t MAX_ENTRY_BYTES = 32 * 1024 * 1024;
        private const size_t MAX_TOTAL_BYTES = 160 * 1024 * 1024;

        private class ZipEntries : GLib.Object {
            public Gee.HashMap<string, GLib.Bytes> map = new Gee.HashMap<string, GLib.Bytes> ();
        }

        private static ZipEntries read_zip_safe (GLib.File file) throws GLib.Error {
            var info = file.query_info (GLib.FileAttribute.STANDARD_SIZE, GLib.FileQueryInfoFlags.NONE, null);
            if (info.has_attribute (GLib.FileAttribute.STANDARD_SIZE)) {
                int64 file_size = info.get_size ();
                if (file_size < 0 || (uint64) file_size > MAX_TOTAL_BYTES) {
                    throw new OfficeInteropError.INVALID_ARCHIVE ("Archive file exceeds safety size cap");
                }
            }

            uint8[] raw;
            file.load_contents (null, out raw, null);
            if ((size_t) raw.length > MAX_TOTAL_BYTES) {
                throw new OfficeInteropError.INVALID_ARCHIVE ("Archive file exceeds safety size cap");
            }

            var reader = new Archive.Read ();
            reader.support_format_zip ();

            if (reader.open_memory (raw) != Archive.Result.OK) {
                throw new OfficeInteropError.INVALID_ARCHIVE ("Cannot open archive: %s", reader.error_string ());
            }

            var result = new ZipEntries ();
            size_t total = 0;
            int count = 0;
            unowned Archive.Entry entry;
            Archive.Result res;

            while ((res = reader.next_header (out entry)) == Archive.Result.OK) {
                if (++count > 2000) {
                    throw new OfficeInteropError.INVALID_ARCHIVE ("Too many archive entries");
                }
                if ((entry.filetype () & Posix.S_IFMT) != Posix.S_IFREG) continue;

                string name = entry.pathname () ?? "";
                if (name.has_prefix ("/") || name.contains ("..") || name.contains ("\\")) {
                    throw new OfficeInteropError.INVALID_ARCHIVE ("Unsafe path in archive: %s", name);
                }

                var buf = new GLib.ByteArray ();
                uint8[] chunk = new uint8[16384];
                ssize_t n;
                while ((n = reader.read_data (chunk)) > 0) {
                    if (buf.len + (size_t) n > MAX_ENTRY_BYTES || total + (size_t) n > MAX_TOTAL_BYTES) {
                        throw new OfficeInteropError.INVALID_ARCHIVE ("Archive entry exceeds safety cap");
                    }
                    buf.append (chunk[0:n]);
                    total += (size_t) n;
                }
                if (n < 0) {
                    throw new OfficeInteropError.INVALID_ARCHIVE ("Corrupt archive entry '%s': %s", name, reader.error_string ());
                }
                result.map[name] = GLib.ByteArray.free_to_bytes ((owned) buf);
            }
            if (res != Archive.Result.EOF) {
                throw new OfficeInteropError.INVALID_ARCHIVE ("Corrupt or truncated archive: %s", reader.error_string ());
            }
            return result;
        }

        private static void write_zip_entries (
            GLib.File target,
            Gee.ArrayList<string> ordered_names,
            Gee.HashMap<string, GLib.Bytes> entries
        ) throws GLib.Error {
            var parent = target.get_parent ();
            string base_name = target.get_basename () ?? "export.zip";
            GLib.File tmp = (parent != null)
                ? parent.get_child (".%s.tmp.%s".printf (base_name, GLib.Uuid.string_random ()))
                : GLib.File.new_for_path (Path.build_filename (Environment.get_tmp_dir (), "%s.tmp.%s".printf (base_name, GLib.Uuid.string_random ())));

            string tmp_path = tmp.get_path ();
            var writer = new Archive.Write ();
            writer.set_format_zip ();
            if (ordered_names.size > 0 && ordered_names[0] == "mimetype") {
                archive_write_set_format_option (writer, "zip", "compression", "store");
            }
            if (writer.open_filename (tmp_path) != Archive.Result.OK) {
                throw new OfficeInteropError.INVALID_ARCHIVE ("Cannot create output archive");
            }

            foreach (string name in ordered_names) {
                var data = entries[name];
                if (data == null) continue;
                var entry = new Archive.Entry ();
                entry.set_pathname (name);
                entry.set_size ((Archive.int64_t) data.length);
                entry.set_filetype (Posix.S_IFREG);
                entry.set_perm (0644);
                if (writer.write_header (entry) != Archive.Result.OK) {
                    writer.close ();
                    try { tmp.delete (null); } catch (GLib.Error e) {}
                    throw new OfficeInteropError.INVALID_ARCHIVE ("Cannot write archive header for %s: %s", name, writer.error_string ());
                }
                if (data.length > 0) {
                    ssize_t written = writer.write_data (data.get_data ());
                    if (written < 0 || (size_t) written != data.length) {
                        writer.close ();
                        try { tmp.delete (null); } catch (GLib.Error e) {}
                        throw new OfficeInteropError.INVALID_ARCHIVE ("Cannot write archive data for %s: %s", name, writer.error_string ());
                    }
                }
            }
            if (writer.close () != Archive.Result.OK) {
                try { tmp.delete (null); } catch (GLib.Error e) {}
                throw new OfficeInteropError.INVALID_ARCHIVE ("Cannot finalize archive: %s", writer.error_string ());
            }
            try {
                tmp.move (target, GLib.FileCopyFlags.OVERWRITE, null, null);
            } catch (GLib.Error e) {
                try { tmp.delete (null); } catch (GLib.Error ignore) {}
                throw e;
            }
        }

        private static AspectRatio aspect_ratio_from_dims (double w, double h) {
            if (w <= 0.0 || h <= 0.0) return AspectRatio.RATIO_16_9;
            double r = w / h;
            AspectRatio[] candidates = {
                AspectRatio.RATIO_4_3,
                AspectRatio.RATIO_16_9,
                AspectRatio.RATIO_16_10,
                AspectRatio.RATIO_3_2,
                AspectRatio.RATIO_5_4
            };
            AspectRatio best = AspectRatio.RATIO_16_9;
            double best_diff = double.MAX;
            foreach (var cand in candidates) {
                double diff = Math.fabs (r - cand.to_double ());
                if (diff < best_diff) {
                    best_diff = diff;
                    best = cand;
                }
            }
            return best;
        }

        // ==================== XML / MARKUP HELPERS ====================

        private static string strip_xml_bom (string raw) {
            string s = raw;
            if (s.has_prefix ("\xef\xbb\xbf")) {
                s = s.substring (3);
            }
            return s.strip ();
        }

        private static string? markup_attr (
            [CCode (array_length = false, array_null_terminated = true)] string[] names,
            [CCode (array_length = false, array_null_terminated = true)] string[] values,
            string target
        ) {
            for (int i = 0; i < names.length && i < values.length; i++) {
                if (names[i] == target) return values[i];
            }
            return null;
        }

        private static void run_markup (string raw_xml, GLib.MarkupParser parser, void* user_data) {
            string clean = strip_xml_bom (raw_xml);
            if (clean.length == 0) return;
            var ctx = new GLib.MarkupParseContext (parser, 0, user_data, null);
            try {
                ctx.parse (clean, (ssize_t) clean.length);
                ctx.end_parse ();
            } catch (GLib.MarkupError e) {
                warning ("Office XML parse warning: %s", e.message);
            }
        }

        private static string table_rows_to_json (Gee.ArrayList<Gee.ArrayList<string>> rows) {
            var b = new Json.Builder ();
            b.begin_array ();
            foreach (var row in rows) {
                b.begin_array ();
                foreach (string cell in row) {
                    b.add_string_value (cell);
                }
                b.end_array ();
            }
            b.end_array ();
            var gen = new Json.Generator ();
            gen.set_root (b.get_root ());
            return gen.to_data (null);
        }

        private static Gee.ArrayList<Gee.ArrayList<string>> parse_table_json_rows (CanvasItemModel item) {
            var rows = new Gee.ArrayList<Gee.ArrayList<string>> ();
            if (item.table_json.strip ().length > 0) {
                try {
                    var parser = new Json.Parser ();
                    parser.load_from_data (item.table_json);
                    var root = parser.get_root ();
                    if (root != null && root.get_node_type () == Json.NodeType.ARRAY) {
                        foreach (var rnode in root.get_array ().get_elements ()) {
                            if (rnode.get_node_type () != Json.NodeType.ARRAY) continue;
                            var row = new Gee.ArrayList<string> ();
                            foreach (var cnode in rnode.get_array ().get_elements ()) {
                                row.add (cnode.get_node_type () == Json.NodeType.VALUE ? (cnode.get_string () ?? "") : "");
                            }
                            if (row.size > 0) rows.add (row);
                        }
                    }
                } catch (GLib.Error e) {}
            }
            if (rows.size == 0 && item.text.strip ().length > 0) {
                foreach (string line in item.text.split ("\n")) {
                    string t = line.strip ();
                    if (t.length == 0) continue;
                    var row = new Gee.ArrayList<string> ();
                    string sep = t.contains ("|") ? "|" : (t.contains ("\t") ? "\t" : ",");
                    foreach (string cell in t.split (sep)) {
                        row.add (cell.strip ());
                    }
                    if (row.size > 0) rows.add (row);
                }
            }
            return rows;
        }

        // ==================== ODP IMPORT & EXPORT ====================

        private class OdpStyleProps : GLib.Object {
            public int font_size_pt = 0;
            public int bold = -1;
            public int italic = -1;
            public string? color = null;
            public string? font_family = null;
            public int text_align = -1;
            public string? fill_color = null;
            public string? stroke_color = null;
            public double stroke_width_cm = 0.0;
        }

        private class OdpGroupCtx : GLib.Object {
            public Gee.ArrayList<CanvasItemModel> items = new Gee.ArrayList<CanvasItemModel> ();
        }

        private class OdpImportState : GLib.Object {
            public Presentation pres;
            public ZipEntries zip;
            public Gee.HashMap<string, string> dp_bg_map = new Gee.HashMap<string, string> ();
            public Gee.HashMap<string, OdpStyleProps> styles = new Gee.HashMap<string, OdpStyleProps> ();
            public double page_w_cm = 28.0;
            public double page_h_cm = 15.75;
            public double scale = 1500.0 / 15.75;
            public double min_x = 0.0;

            public string cur_style_name = "";
            public SlideModel? cur_slide = null;
            public bool in_notes = false;
            public StringBuilder notes_buf = new StringBuilder ();
            public bool in_frame = false;
            public double fx = 120.0;
            public double fy = 120.0;
            public double fw = 800.0;
            public double fh = 200.0;
            public double f_rot = 0.0;
            public string frame_style = "";
            public bool in_textbox = false;
            public StringBuilder text_buf = new StringBuilder ();
            public string active_text_style = "";
            public int active_align = 0;
            public bool capture_text = false;
            public bool in_table = false;
            public Gee.ArrayList<Gee.ArrayList<string>>? table_rows = null;
            public Gee.ArrayList<string>? cur_row = null;
            public bool in_cell = false;
            public StringBuilder cell_buf = new StringBuilder ();
            public CanvasItemModel? pending_shape = null;
            public StringBuilder shape_text_buf = new StringBuilder ();
            public Gee.ArrayList<OdpGroupCtx> group_stack = new Gee.ArrayList<OdpGroupCtx> ();

            public OdpImportState (Presentation pres, ZipEntries zip) {
                this.pres = pres;
                this.zip = zip;
                this.min_x = pres.aspect_ratio.min_x ();
            }

            public void add_item (CanvasItemModel item) {
                if (group_stack.size > 0) {
                    group_stack[group_stack.size - 1].items.add (item);
                } else if (cur_slide != null) {
                    cur_slide.items.add (item);
                }
            }
        }

        private static double parse_odf_rotate_deg (string? transform) {
            if (transform == null) return 0.0;
            int idx = transform.index_of ("rotate");
            if (idx < 0) return 0.0;
            int op = transform.index_of_char ('(', idx);
            int cl = transform.index_of_char (')', op + 1);
            if (op < 0 || cl <= op) return 0.0;
            double rad = 0.0;
            if (double.try_parse (transform.substring (op + 1, cl - op - 1).strip (), out rad)) {
                return -rad * 180.0 / Math.PI;
            }
            return 0.0;
        }

        private static int parse_odf_align (string? align) {
            if (align == null) return -1;
            switch (align.strip ().down ()) {
                case "center": return 1;
                case "end":
                case "right": return 2;
                case "justify": return 3;
                case "start":
                case "left": return 0;
                default: return -1;
            }
        }

        private static void odp_start_el (
            GLib.MarkupParseContext ctx,
            string ename,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_names,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_values
        ) throws GLib.MarkupError {
            unowned OdpImportState st = (OdpImportState) ctx.get_user_data ();

            if (ename == "style:page-layout-properties") {
                double pw = parse_odf_len (markup_attr (attr_names, attr_values, "fo:page-width"), 0.0);
                double ph = parse_odf_len (markup_attr (attr_names, attr_values, "fo:page-height"), 0.0);
                if (pw > 0.0 && ph > 0.0) {
                    st.page_w_cm = pw;
                    st.page_h_cm = ph;
                    st.pres.aspect_ratio = aspect_ratio_from_dims (pw, ph);
                    st.scale = 1500.0 / st.page_h_cm;
                    st.min_x = st.pres.aspect_ratio.min_x ();
                }
            } else if (ename == "style:style") {
                st.cur_style_name = markup_attr (attr_names, attr_values, "style:name") ?? "";
                if (st.cur_style_name != "" && !st.styles.has_key (st.cur_style_name)) {
                    st.styles[st.cur_style_name] = new OdpStyleProps ();
                }
            } else if (ename == "style:drawing-page-properties" && st.cur_style_name != "") {
                string? fc = markup_attr (attr_names, attr_values, "draw:fill-color");
                if (fc != null && fc.strip () != "") {
                    st.dp_bg_map[st.cur_style_name] = fc.strip ();
                }
            } else if (ename == "style:text-properties" && st.cur_style_name != "") {
                var sp = st.styles[st.cur_style_name];
                string? fsz = markup_attr (attr_names, attr_values, "fo:font-size");
                if (fsz != null && fsz.has_suffix ("pt")) {
                    double pt = 0.0;
                    if (double.try_parse (fsz.substring (0, fsz.length - 2).strip (), out pt) && pt > 0.0) {
                        sp.font_size_pt = ((int) Math.round (pt)).clamp (6, 200);
                    }
                }
                string? fw = markup_attr (attr_names, attr_values, "fo:font-weight");
                if (fw != null) sp.bold = (fw.down () == "bold" || fw == "700") ? 1 : 0;
                string? fs = markup_attr (attr_names, attr_values, "fo:font-style");
                if (fs != null) sp.italic = (fs.down () == "italic" || fs.down () == "oblique") ? 1 : 0;
                string? col = markup_attr (attr_names, attr_values, "fo:color");
                if (col != null && col.strip () != "") sp.color = col.strip ();
                string? ff = markup_attr (attr_names, attr_values, "fo:font-family")
                    ?? markup_attr (attr_names, attr_values, "style:font-name");
                if (ff != null && ff.strip () != "") sp.font_family = ff.strip ();
            } else if (ename == "style:paragraph-properties" && st.cur_style_name != "") {
                int al = parse_odf_align (markup_attr (attr_names, attr_values, "fo:text-align"));
                if (al >= 0) st.styles[st.cur_style_name].text_align = al;
            } else if (ename == "style:graphic-properties" && st.cur_style_name != "") {
                var sp = st.styles[st.cur_style_name];
                string? fc = markup_attr (attr_names, attr_values, "draw:fill-color");
                if (fc != null && fc.strip () != "") sp.fill_color = fc.strip ();
                string? sc = markup_attr (attr_names, attr_values, "svg:stroke-color");
                if (sc != null && sc.strip () != "") sp.stroke_color = sc.strip ();
                double sw = parse_odf_len (markup_attr (attr_names, attr_values, "svg:stroke-width"), 0.0);
                if (sw > 0.0) sp.stroke_width_cm = sw;
            } else if (ename == "draw:page") {
                st.cur_slide = new SlideModel ();
                string? sname = markup_attr (attr_names, attr_values, "draw:style-name");
                if (sname != null && st.dp_bg_map.has_key (sname)) {
                    st.cur_slide.background_color = st.dp_bg_map[sname];
                } else {
                    st.cur_slide.background_color = "#FFFFFF";
                }
                st.pres.slides.add (st.cur_slide);
            } else if (ename == "presentation:notes") {
                st.in_notes = true;
                st.notes_buf.truncate (0);
            } else if (ename == "draw:g" && !st.in_notes && st.cur_slide != null) {
                st.group_stack.add (new OdpGroupCtx ());
            } else if (ename == "draw:frame" && st.cur_slide != null) {
                st.in_frame = true;
                st.fx = parse_odf_len (markup_attr (attr_names, attr_values, "svg:x"), 2.0) * st.scale + st.min_x;
                st.fy = parse_odf_len (markup_attr (attr_names, attr_values, "svg:y"), 2.0) * st.scale;
                st.fw = double.max (120.0, parse_odf_len (markup_attr (attr_names, attr_values, "svg:width"), 20.0) * st.scale);
                st.fh = double.max (60.0, parse_odf_len (markup_attr (attr_names, attr_values, "svg:height"), 6.0) * st.scale);
                st.f_rot = parse_odf_rotate_deg (markup_attr (attr_names, attr_values, "draw:transform"));
                st.frame_style = markup_attr (attr_names, attr_values, "draw:style-name") ?? "";
            } else if (ename == "draw:text-box" && st.in_frame) {
                st.in_textbox = true;
                st.text_buf.truncate (0);
                st.active_text_style = st.frame_style;
                st.active_align = 0;
            } else if (ename == "table:table" && st.in_frame && !st.in_notes) {
                st.in_table = true;
                st.table_rows = new Gee.ArrayList<Gee.ArrayList<string>> ();
            } else if (ename == "table:table-row" && st.in_table) {
                st.cur_row = new Gee.ArrayList<string> ();
            } else if (ename == "table:table-cell" && st.in_table) {
                st.in_cell = true;
                st.cell_buf.truncate (0);
            } else if (ename == "draw:image" && st.in_frame && !st.in_notes && st.cur_slide != null) {
                string? href = markup_attr (attr_names, attr_values, "xlink:href");
                if (href != null) {
                    string norm = href.strip ();
                    if (norm.has_prefix ("./")) norm = norm.substring (2);
                    if (norm.has_prefix ("/")) norm = norm.substring (1);
                    norm = GLib.Uri.unescape_string (norm) ?? norm;
                    if (st.zip.map.has_key (norm)) {
                        string ext = ext_from_name (norm);
                        var asset = st.pres.assets.add_bytes (st.zip.map[norm], ext);
                        if (asset != null) {
                            var img = new CanvasItemModel (CanvasItemType.IMAGE);
                            img.x = st.fx; img.y = st.fy; img.width = st.fw; img.height = st.fh;
                            img.rotation_deg = st.f_rot;
                            img.asset_id = asset.id;
                            st.add_item (img);
                        }
                    }
                }
            } else if ((ename == "draw:custom-shape" || ename == "draw:rect" || ename == "draw:ellipse") && !st.in_notes && st.cur_slide != null) {
                double sx = parse_odf_len (markup_attr (attr_names, attr_values, "svg:x"), 2.0) * st.scale + st.min_x;
                double sy = parse_odf_len (markup_attr (attr_names, attr_values, "svg:y"), 2.0) * st.scale;
                double sw = double.max (60.0, parse_odf_len (markup_attr (attr_names, attr_values, "svg:width"), 8.0) * st.scale);
                double sh = double.max (60.0, parse_odf_len (markup_attr (attr_names, attr_values, "svg:height"), 6.0) * st.scale);
                string? gs = markup_attr (attr_names, attr_values, "draw:style-name");
                string? fill = markup_attr (attr_names, attr_values, "draw:fill-color");
                if ((fill == null || fill == "") && gs != null && st.styles.has_key (gs)) {
                    fill = st.styles[gs].fill_color;
                }
                var shape = new CanvasItemModel (CanvasItemType.SHAPE);
                shape.x = sx; shape.y = sy; shape.width = sw; shape.height = sh;
                shape.rotation_deg = parse_odf_rotate_deg (markup_attr (attr_names, attr_values, "draw:transform"));
                shape.background_color = (fill != null && fill != "") ? fill : "#3584E4";
                if (gs != null && st.styles.has_key (gs)) {
                    var sp = st.styles[gs];
                    if (sp.stroke_color != null) shape.stroke_color = sp.stroke_color;
                    if (sp.stroke_width_cm > 0.0) shape.stroke_width = sp.stroke_width_cm * st.scale;
                }
                if (ename == "draw:ellipse") {
                    shape.shape_kind = "ellipse";
                }
                st.pending_shape = shape;
                st.shape_text_buf.truncate (0);
            } else if (ename == "draw:enhanced-geometry" && st.pending_shape != null) {
                string? dtype = markup_attr (attr_names, attr_values, "draw:type");
                if (dtype != null) {
                    string low = dtype.down ();
                    if (low.contains ("round")) {
                        st.pending_shape.border_radius = 16;
                        st.pending_shape.shape_kind = "roundrect";
                    } else if (low.contains ("ellipse")) {
                        st.pending_shape.shape_kind = "ellipse";
                    }
                }
            } else if (ename == "text:p" || ename == "text:h") {
                st.capture_text = true;
                string? ps = markup_attr (attr_names, attr_values, "text:style-name");
                if (ps != null && st.styles.has_key (ps)) {
                    if (st.styles[ps].text_align >= 0) st.active_align = st.styles[ps].text_align;
                    if (st.active_text_style == "") st.active_text_style = ps;
                }
            } else if (ename == "text:span") {
                string? ts = markup_attr (attr_names, attr_values, "text:style-name");
                if (ts != null && ts != "" && st.active_text_style == "") {
                    st.active_text_style = ts;
                }
            } else if (ename == "text:line-break") {
                if (st.in_textbox) st.text_buf.append_c ('\n');
                else if (st.in_cell) st.cell_buf.append_c ('\n');
            }
        }

        private static void odp_text_el (GLib.MarkupParseContext ctx, string text, size_t len) throws GLib.MarkupError {
            unowned OdpImportState st = (OdpImportState) ctx.get_user_data ();
            if (!st.capture_text) return;
            if (st.in_cell) {
                st.cell_buf.append (text);
            } else if (st.in_textbox) {
                st.text_buf.append (text);
            } else if (st.pending_shape != null) {
                st.shape_text_buf.append (text);
            }
        }

        private static void odp_end_el (GLib.MarkupParseContext ctx, string ename) throws GLib.MarkupError {
            unowned OdpImportState st = (OdpImportState) ctx.get_user_data ();

            if (ename == "style:style") {
                st.cur_style_name = "";
            } else if (ename == "text:p" || ename == "text:h") {
                st.capture_text = false;
                if (st.in_cell && st.cell_buf.len > 0) {
                    st.cell_buf.append_c ('\n');
                } else if (st.in_textbox && st.text_buf.len > 0) {
                    st.text_buf.append_c ('\n');
                } else if (st.pending_shape != null && st.shape_text_buf.len > 0) {
                    st.shape_text_buf.append_c ('\n');
                }
            } else if (ename == "table:table-cell" && st.in_table) {
                if (st.cur_row != null) {
                    st.cur_row.add (st.cell_buf.str.strip ());
                }
                st.cell_buf.truncate (0);
                st.in_cell = false;
            } else if (ename == "table:table-row" && st.in_table) {
                if (st.table_rows != null && st.cur_row != null && st.cur_row.size > 0) {
                    st.table_rows.add (st.cur_row);
                }
                st.cur_row = null;
            } else if (ename == "table:table" && st.in_table) {
                if (st.table_rows != null && st.table_rows.size > 0 && st.cur_slide != null) {
                    var tbl = new CanvasItemModel (CanvasItemType.TABLE);
                    tbl.x = st.fx; tbl.y = st.fy; tbl.width = st.fw; tbl.height = st.fh;
                    tbl.rotation_deg = st.f_rot;
                    tbl.table_json = table_rows_to_json (st.table_rows);
                    tbl.color = "#1E1F24";
                    tbl.font_size = 18;
                    st.add_item (tbl);
                }
                st.in_table = false;
                st.table_rows = null;
            } else if (ename == "draw:text-box" && st.in_textbox && st.cur_slide != null) {
                string body = st.text_buf.str.strip ();
                if (st.in_notes) {
                    if (body.length > 0) {
                        if (st.notes_buf.len > 0) st.notes_buf.append_c ('\n');
                        st.notes_buf.append (body);
                    }
                } else if (body.length > 0) {
                    var item = new CanvasItemModel (CanvasItemType.TEXT);
                    item.x = st.fx; item.y = st.fy; item.width = st.fw; item.height = st.fh;
                    item.rotation_deg = st.f_rot;
                    item.text = body;
                    item.color = "#1E1F24";
                    item.font_size = 24;
                    item.justification = st.active_align;
                    if (st.active_text_style != "" && st.styles.has_key (st.active_text_style)) {
                        var sp = st.styles[st.active_text_style];
                        if (sp.font_size_pt > 0) item.font_size = sp.font_size_pt;
                        if (sp.color != null) item.color = sp.color;
                        if (sp.font_family != null) item.font_family = sp.font_family;
                        if (sp.text_align >= 0) item.justification = sp.text_align;
                        if (sp.bold == 1 && sp.italic == 1) item.font_style = "Bold Italic";
                        else if (sp.bold == 1) item.font_style = "Bold";
                        else if (sp.italic == 1) item.font_style = "Italic";
                    }
                    st.add_item (item);
                }
                st.in_textbox = false;
            } else if (ename == "draw:frame") {
                st.in_frame = false;
            } else if (ename == "draw:custom-shape" || ename == "draw:rect" || ename == "draw:ellipse") {
                if (st.pending_shape != null) {
                    var shape = st.pending_shape;
                    st.add_item (shape);
                    string stxt = st.shape_text_buf.str.strip ();
                    if (stxt.length > 0) {
                        var t = new CanvasItemModel (CanvasItemType.TEXT);
                        t.x = shape.x; t.y = shape.y; t.width = shape.width; t.height = shape.height;
                        t.text = stxt;
                        t.color = "#FFFFFF";
                        t.justification = 1;
                        st.add_item (t);
                    }
                    st.pending_shape = null;
                    st.shape_text_buf.truncate (0);
                }
            } else if (ename == "draw:g") {
                if (st.group_stack.size > 0) {
                    var ctx_g = st.group_stack.remove_at (st.group_stack.size - 1);
                    if (ctx_g.items.size > 0) {
                        double gx1 = double.MAX, gy1 = double.MAX, gx2 = -double.MAX, gy2 = -double.MAX;
                        foreach (var ch in ctx_g.items) {
                            if (ch.x < gx1) gx1 = ch.x;
                            if (ch.y < gy1) gy1 = ch.y;
                            if (ch.x + ch.width > gx2) gx2 = ch.x + ch.width;
                            if (ch.y + ch.height > gy2) gy2 = ch.y + ch.height;
                        }
                        var grp = new CanvasItemModel (CanvasItemType.GROUP);
                        grp.x = gx1; grp.y = gy1;
                        grp.width = double.max (40.0, gx2 - gx1);
                        grp.height = double.max (40.0, gy2 - gy1);
                        foreach (var ch in ctx_g.items) grp.children.add (ch);
                        st.add_item (grp);
                    }
                }
            } else if (ename == "presentation:notes") {
                if (st.cur_slide != null && st.notes_buf.len > 0) {
                    st.cur_slide.notes = st.notes_buf.str.strip ();
                }
                st.notes_buf.truncate (0);
                st.in_notes = false;
            }
        }

        public static Presentation import_odp (GLib.File file) throws GLib.Error {
            var zip = read_zip_safe (file);
            var content_bytes = zip.map["content.xml"];
            if (content_bytes == null) {
                throw new OfficeInteropError.INVALID_ARCHIVE ("Missing content.xml in ODP file");
            }

            var pres = new Presentation (EngineKind.CANVAS);
            pres.slides.clear ();
            pres.title = strip_ext (file.get_basename () ?? "Presentation");
            pres.suggested_filename = pres.title + ".belfalas";
            pres.save_file = null;

            var state = new OdpImportState (pres, zip);
            var parser = GLib.MarkupParser () {
                start_element = odp_start_el,
                end_element = odp_end_el,
                text = odp_text_el
            };

            if (zip.map.has_key ("styles.xml")) {
                run_markup (bytes_to_string (zip.map["styles.xml"]), parser, state);
            }
            run_markup (bytes_to_string (content_bytes), parser, state);

            if (pres.slides.size == 0) {
                pres.slides.add (new SlideModel ());
            }
            return pres;
        }

        private static string odf_align (int justification) {
            switch (justification) {
                case 1: return "center";
                case 2: return "end";
                case 3: return "justify";
                default: return "start";
            }
        }

        private static void append_odp_item (
            CanvasItemModel item,
            Presentation pres,
            double min_x,
            double scale,
            ref int style_counter,
            StringBuilder auto_styles,
            StringBuilder body_xml,
            Gee.HashMap<string, GLib.Bytes> entries,
            Gee.ArrayList<string> order,
            StringBuilder manifest
        ) {
            double x_cm = (item.x - min_x) / scale;
            double y_cm = item.y / scale;
            double w_cm = double.max (1.5, item.width / scale);
            double h_cm = double.max (1.0, item.height / scale);

            if (item.item_type == CanvasItemType.GROUP) {
                body_xml.append ("<draw:g>\n");
                foreach (var child in item.children) {
                    append_odp_item (child, pres, min_x, scale, ref style_counter, auto_styles, body_xml, entries, order, manifest);
                }
                body_xml.append ("</draw:g>\n");
                return;
            }

            if (item.item_type == CanvasItemType.TEXT || item.item_type == CanvasItemType.EQUATION) {
                string txt = (item.item_type == CanvasItemType.EQUATION && item.latex_source.strip () != "")
                    ? item.latex_source
                    : item.text;
                string p_style = "P%d".printf (item.justification.clamp (0, 3));
                string t_style = "T%d".printf (++style_counter);
                string fstyle = item.font_style.down ();
                string fw = fstyle.contains ("bold") ? "bold" : "normal";
                string fs = (fstyle.contains ("italic") || fstyle.contains ("oblique") || item.item_type == CanvasItemType.EQUATION) ? "italic" : "normal";
                string col = "#" + hex6 (item.color, "1E1F24");
                string ff = GLib.Markup.escape_text (item.font_family.length > 0 ? item.font_family : "Sans");
                int fsz = item.font_size.clamp (6, 200);
                auto_styles.append_printf (
                    "<style:style style:name=\"%s\" style:family=\"text\"><style:text-properties fo:font-size=\"%dpt\" fo:font-weight=\"%s\" fo:font-style=\"%s\" fo:color=\"%s\" fo:font-family=\"%s\"/></style:style>\n",
                    t_style, fsz, fw, fs, col, ff
                );

                var paras = new StringBuilder ();
                string[] lines = txt.split ("\n");
                foreach (string line in lines) {
                    paras.append_printf (
                        "<text:p text:style-name=\"%s\"><text:span text:style-name=\"%s\">%s</text:span></text:p>",
                        p_style, t_style, GLib.Markup.escape_text (line)
                    );
                }
                if (lines.length == 0) {
                    paras.append_printf ("<text:p text:style-name=\"%s\"><text:span text:style-name=\"%s\"></text:span></text:p>", p_style, t_style);
                }
                body_xml.append_printf (
                    "<draw:frame svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\"><draw:text-box>%s</draw:text-box></draw:frame>\n",
                    x_cm, y_cm, w_cm, h_cm, paras.str
                );
            } else if (item.item_type == CanvasItemType.TABLE) {
                var rows = parse_table_json_rows (item);
                if (rows.size > 0) {
                    int ncols = 1;
                    foreach (var r in rows) { if (r.size > ncols) ncols = r.size; }
                    var tbl_xml = new StringBuilder ();
                    tbl_xml.append ("<table:table>");
                    for (int c = 0; c < ncols; c++) {
                        tbl_xml.append ("<table:table-column/>");
                    }
                    foreach (var r in rows) {
                        tbl_xml.append ("<table:table-row>");
                        for (int c = 0; c < ncols; c++) {
                            string val = (c < r.size) ? r[c] : "";
                            tbl_xml.append_printf ("<table:table-cell><text:p>%s</text:p></table:table-cell>", GLib.Markup.escape_text (val));
                        }
                        tbl_xml.append ("</table:table-row>");
                    }
                    tbl_xml.append ("</table:table>");
                    body_xml.append_printf (
                        "<draw:frame svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\">%s</draw:frame>\n",
                        x_cm, y_cm, w_cm, h_cm, tbl_xml.str
                    );
                }
            } else if (item.item_type == CanvasItemType.SHAPE) {
                string fill_hex = "#" + hex6 (item.background_color, "3584E4");
                string g_style = "G%d".printf (++style_counter);
                string stroke_attr = (item.stroke_width > 0.0 && item.stroke_color.strip () != "")
                    ? " draw:stroke=\"solid\" svg:stroke-color=\"#%s\" svg:stroke-width=\"%.2fcm\"".printf (hex6 (item.stroke_color, "1E1F24"), item.stroke_width / scale)
                    : " draw:stroke=\"none\"";
                auto_styles.append_printf (
                    "<style:style style:name=\"%s\" style:family=\"graphic\"><style:graphic-properties draw:fill=\"solid\" draw:fill-color=\"%s\"%s/></style:style>\n",
                    g_style, fill_hex, stroke_attr
                );
                string kind = item.shape_kind.strip ().down ();
                string dtype = (kind == "ellipse" || kind == "circle") ? "ellipse"
                    : (item.border_radius > 0 || kind == "roundrect") ? "round-rectangle"
                    : "rectangle";
                body_xml.append_printf (
                    "<draw:custom-shape draw:style-name=\"%s\" svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\" draw:fill=\"solid\" draw:fill-color=\"%s\"><draw:enhanced-geometry draw:type=\"%s\"/></draw:custom-shape>\n",
                    g_style, x_cm, y_cm, w_cm, h_cm, fill_hex, dtype
                );
            } else if (item.item_type == CanvasItemType.IMAGE) {
                var asset = pres.assets.get_by_id (item.asset_id);
                if (asset != null) {
                    string pic_path = "Pictures/" + asset.filename;
                    string esc_pic = GLib.Markup.escape_text (pic_path);
                    string esc_mime = GLib.Markup.escape_text (asset.mime_type);
                    if (!entries.has_key (pic_path)) {
                        order.add (pic_path);
                        entries[pic_path] = asset.data;
                        manifest.append_printf ("  <manifest:file-entry manifest:full-path=\"%s\" manifest:media-type=\"%s\"/>\n", esc_pic, esc_mime);
                    }
                    body_xml.append_printf (
                        "<draw:frame svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\"><draw:image xlink:href=\"%s\" xlink:type=\"simple\"/></draw:frame>\n",
                        x_cm, y_cm, w_cm, h_cm, esc_pic
                    );
                }
            }
        }

        public static void export_odp (Presentation pres, GLib.File dest) throws GLib.Error {
            var entries = new Gee.HashMap<string, GLib.Bytes> ();
            var order = new Gee.ArrayList<string> ();

            string mime = "application/vnd.oasis.opendocument.presentation";
            order.add ("mimetype");
            entries["mimetype"] = new GLib.Bytes (mime.data);

            var manifest = new StringBuilder ();
            manifest.append ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
            manifest.append ("<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\">\n");
            manifest.append ("  <manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"application/vnd.oasis.opendocument.presentation\"/>\n");
            manifest.append ("  <manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"/>\n");
            manifest.append ("  <manifest:file-entry manifest:full-path=\"styles.xml\" manifest:media-type=\"text/xml\"/>\n");

            double page_h_cm = 15.75;
            double page_w_cm = page_h_cm * pres.aspect_ratio.to_double ();
            double scale = 1500.0 / page_h_cm;
            double min_x = pres.aspect_ratio.min_x ();

            var auto_styles = new StringBuilder ();
            for (int a = 0; a <= 3; a++) {
                auto_styles.append_printf (
                    "<style:style style:name=\"P%d\" style:family=\"paragraph\"><style:paragraph-properties fo:text-align=\"%s\"/></style:style>\n",
                    a, odf_align (a)
                );
            }
            var body_xml = new StringBuilder ();
            int style_counter = 0;

            if (pres.engine == EngineKind.CANVAS) {
                for (int i = 0; i < pres.slides.size; i++) {
                    var slide = pres.slides[i];
                    string bg_hex = "#" + hex6 (slide.background_color, "FFFFFF");
                    auto_styles.append_printf ("<style:style style:name=\"dp%d\" style:family=\"drawing-page\"><style:drawing-page-properties draw:fill=\"solid\" draw:fill-color=\"%s\"/></style:style>\n", i + 1, bg_hex);
                    body_xml.append_printf ("<draw:page draw:name=\"Slide%d\" draw:style-name=\"dp%d\" draw:master-page-name=\"Default\">\n", i + 1, i + 1);
                    foreach (var item in slide.items) {
                        append_odp_item (item, pres, min_x, scale, ref style_counter, auto_styles, body_xml, entries, order, manifest);
                    }
                    if (slide.notes.strip ().length > 0) {
                        body_xml.append_printf ("<presentation:notes><draw:frame svg:x=\"2cm\" svg:y=\"12cm\" svg:width=\"17cm\" svg:height=\"10cm\"><draw:text-box><text:p>%s</text:p></draw:text-box></draw:frame></presentation:notes>\n",
                            GLib.Markup.escape_text (slide.notes));
                    }
                    body_xml.append ("</draw:page>\n");
                }
            } else {
                var text_slides = extract_slides_text (pres);
                string t_title = "T%d".printf (++style_counter);
                string t_body = "T%d".printf (++style_counter);
                auto_styles.append_printf ("<style:style style:name=\"%s\" style:family=\"text\"><style:text-properties fo:font-size=\"32pt\" fo:font-weight=\"bold\" fo:color=\"#1E1F24\"/></style:style>\n", t_title);
                auto_styles.append_printf ("<style:style style:name=\"%s\" style:family=\"text\"><style:text-properties fo:font-size=\"18pt\" fo:color=\"#2E3440\"/></style:style>\n", t_body);

                for (int i = 0; i < text_slides.size; i++) {
                    var blocks = text_slides[i];
                    auto_styles.append_printf ("<style:style style:name=\"dp%d\" style:family=\"drawing-page\"><style:drawing-page-properties draw:fill=\"solid\" draw:fill-color=\"#FFFFFF\"/></style:style>\n", i + 1);
                    body_xml.append_printf ("<draw:page draw:name=\"Slide%d\" draw:style-name=\"dp%d\" draw:master-page-name=\"Default\">\n", i + 1, i + 1);
                    double cur_y_cm = 1.6;
                    for (int b = 0; b < blocks.size; b++) {
                        string blk = blocks[b].strip ();
                        if (blk.length == 0) continue;
                        string ts = (b == 0) ? t_title : t_body;
                        double box_h = (b == 0) ? 2.6 : double.max (3.0, page_h_cm - cur_y_cm - 1.5);
                        var paras = new StringBuilder ();
                        foreach (string line in blk.split ("\n")) {
                            paras.append_printf ("<text:p text:style-name=\"P0\"><text:span text:style-name=\"%s\">%s</text:span></text:p>",
                                ts, GLib.Markup.escape_text (line));
                        }
                        body_xml.append_printf (
                            "<draw:frame svg:x=\"1.8cm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\"><draw:text-box>%s</draw:text-box></draw:frame>\n",
                            cur_y_cm, page_w_cm - 3.6, box_h, paras.str
                        );
                        cur_y_cm += box_h + 0.6;
                    }
                    body_xml.append ("</draw:page>\n");
                }
            }

            var content = new StringBuilder ();
            content.append ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
            content.append ("<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:style=\"urn:oasis:names:tc:opendocument:xmlns:style:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:svg=\"urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0\" xmlns:fo=\"urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" xmlns:presentation=\"urn:oasis:names:tc:opendocument:xmlns:presentation:1.0\" office:version=\"1.2\">\n");
            content.append ("<office:automatic-styles>\n").append (auto_styles.str).append ("</office:automatic-styles>\n");
            content.append ("<office:body><office:presentation>\n").append (body_xml.str);
            content.append ("</office:presentation></office:body></office:document-content>\n");
            manifest.append ("</manifest:manifest>\n");

            string styles = """<?xml version="1.0" encoding="UTF-8"?>
<office:document-styles xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" office:version="1.2">
<office:automatic-styles><style:page-layout style:name="PM1"><style:page-layout-properties fo:page-width="%.2fcm" fo:page-height="%.2fcm" style:print-orientation="landscape"/></style:page-layout></office:automatic-styles>
<office:master-styles><style:master-page style:name="Default" style:page-layout-name="PM1"/></office:master-styles>
</office:document-styles>""".printf (page_w_cm, page_h_cm);

            order.add ("styles.xml");
            entries["styles.xml"] = new GLib.Bytes (styles.data);
            order.add ("content.xml");
            entries["content.xml"] = new GLib.Bytes (content.str.data);
            order.add ("META-INF/manifest.xml");
            entries["META-INF/manifest.xml"] = new GLib.Bytes (manifest.str.data);

            write_zip_entries (dest, order, entries);
        }

        // ==================== PPTX IMPORT & EXPORT ====================

        private class PptxPresSizeState : GLib.Object {
            public double emu_w = 12192000.0;
            public double emu_h = 6858000.0;
            public bool found = false;
        }

        private static void pptx_pres_start_el (
            GLib.MarkupParseContext ctx,
            string ename,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_names,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_values
        ) throws GLib.MarkupError {
            unowned PptxPresSizeState st = (PptxPresSizeState) ctx.get_user_data ();
            if (ename == "p:sldSz") {
                string? scx = markup_attr (attr_names, attr_values, "cx");
                string? scy = markup_attr (attr_names, attr_values, "cy");
                int64 cx_val = 0, cy_val = 0;
                if (scx != null && scy != null && int64.try_parse (scx, out cx_val) && int64.try_parse (scy, out cy_val) && cx_val > 0 && cy_val > 0) {
                    st.emu_w = (double) cx_val;
                    st.emu_h = (double) cy_val;
                    st.found = true;
                }
            }
        }

        private class PptxThemeState : GLib.Object {
            public Gee.HashMap<string, string> colors = new Gee.HashMap<string, string> ();
            public string major_font = "Sans";
            public string minor_font = "Sans";
            public string cur_slot = "";
            public string font_section = "";
        }

        private static void pptx_theme_start_el (
            GLib.MarkupParseContext ctx,
            string ename,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_names,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_values
        ) throws GLib.MarkupError {
            unowned PptxThemeState st = (PptxThemeState) ctx.get_user_data ();
            switch (ename) {
                case "a:dk1": case "a:lt1": case "a:dk2": case "a:lt2":
                case "a:accent1": case "a:accent2": case "a:accent3":
                case "a:accent4": case "a:accent5": case "a:accent6":
                case "a:hlink": case "a:folHlink":
                    st.cur_slot = ename.substring (2);
                    break;
                case "a:srgbClr":
                    if (st.cur_slot != "") {
                        string? v = markup_attr (attr_names, attr_values, "val");
                        if (v != null && v.length >= 6) {
                            st.colors[st.cur_slot] = v.substring (0, 6).up ();
                        }
                    }
                    break;
                case "a:sysClr":
                    if (st.cur_slot != "" && !st.colors.has_key (st.cur_slot)) {
                        string? v = markup_attr (attr_names, attr_values, "lastClr");
                        if (v != null && v.length >= 6) {
                            st.colors[st.cur_slot] = v.substring (0, 6).up ();
                        }
                    }
                    break;
                case "a:majorFont":
                    st.font_section = "major";
                    break;
                case "a:minorFont":
                    st.font_section = "minor";
                    break;
                case "a:latin":
                    string? tf = markup_attr (attr_names, attr_values, "typeface");
                    if (tf != null && tf.strip () != "") {
                        if (st.font_section == "major") st.major_font = tf.strip ();
                        else if (st.font_section == "minor") st.minor_font = tf.strip ();
                    }
                    break;
                default:
                    break;
            }
        }

        private static void pptx_theme_end_el (GLib.MarkupParseContext ctx, string ename) throws GLib.MarkupError {
            unowned PptxThemeState st = (PptxThemeState) ctx.get_user_data ();
            if (ename == "a:majorFont" || ename == "a:minorFont") {
                st.font_section = "";
            } else if (ename.has_prefix ("a:") && ename.substring (2) == st.cur_slot) {
                st.cur_slot = "";
            }
        }

        private class PptxRelsState : GLib.Object {
            public string base_dir;
            public Gee.HashMap<string, string> rels_map = new Gee.HashMap<string, string> ();
            public string? notes_target = null;
            public string? layout_target = null;
            public string? master_target = null;

            public PptxRelsState (string base_dir) {
                this.base_dir = base_dir;
            }
        }

        private static string resolve_pptx_rel_target (string base_dir, string raw_target) {
            string resolved = GLib.Uri.unescape_string (raw_target) ?? raw_target;
            if (resolved.has_prefix ("/")) {
                return resolved.substring (1);
            }
            if (resolved.has_prefix ("../")) {
                string parent = Path.get_dirname (base_dir);
                while (resolved.has_prefix ("../")) {
                    resolved = resolved.substring (3);
                    parent = (parent == "." || parent == "ppt") ? "ppt" : Path.get_dirname (parent);
                }
                return (parent == "." || parent == "") ? resolved : (parent + "/" + resolved);
            }
            if (resolved.has_prefix ("ppt/")) return resolved;
            return base_dir + "/" + resolved;
        }

        private static void pptx_rels_start_el (
            GLib.MarkupParseContext ctx,
            string ename,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_names,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_values
        ) throws GLib.MarkupError {
            unowned PptxRelsState st = (PptxRelsState) ctx.get_user_data ();
            if (ename != "Relationship") return;
            string? rid = markup_attr (attr_names, attr_values, "Id");
            string? target = markup_attr (attr_names, attr_values, "Target");
            string? rtype = markup_attr (attr_names, attr_values, "Type");
            if (rid == null || target == null) return;
            string resolved = resolve_pptx_rel_target (st.base_dir, target);
            st.rels_map[rid] = resolved;
            if ((rtype != null && rtype.contains ("notesSlide")) || resolved.contains ("notesSlides/")) {
                st.notes_target = resolved;
            } else if ((rtype != null && rtype.contains ("slideLayout")) || resolved.contains ("slideLayouts/")) {
                st.layout_target = resolved;
            } else if ((rtype != null && rtype.contains ("slideMaster")) || resolved.contains ("slideMasters/")) {
                st.master_target = resolved;
            }
        }

        private class PptxGroupFrame : GLib.Object {
            public int64 off_x = 0;
            public int64 off_y = 0;
            public int64 ext_cx = 0;
            public int64 ext_cy = 0;
            public int64 ch_off_x = 0;
            public int64 ch_off_y = 0;
            public int64 ch_ext_cx = 0;
            public int64 ch_ext_cy = 0;
            public double rot_deg = 0.0;
            public Gee.ArrayList<CanvasItemModel> items = new Gee.ArrayList<CanvasItemModel> ();
        }

        private class PptxSlideState : GLib.Object {
            public Presentation pres;
            public ZipEntries zip;
            public Gee.HashMap<string, string> rels_map;
            public Gee.HashMap<string, string> theme_colors;
            public string major_font;
            public string minor_font;
            public double emu_scale;
            public string c_sld_name = "";
            public string? bg_hex = null;
            public Gee.ArrayList<CanvasItemModel> items = new Gee.ArrayList<CanvasItemModel> ();
            public Gee.ArrayList<PptxGroupFrame> group_stack = new Gee.ArrayList<PptxGroupFrame> ();

            public bool in_bg = false;
            public bool in_grp_sp_pr = false;
            public bool in_sp_pr = false;
            public bool in_ln = false;
            public bool in_txbody = false;
            public bool in_rpr = false;
            public bool in_t = false;
            public bool in_tbl = false;
            public bool in_gf_xfrm = false;
            public int shape_idx = 0;
            public bool is_placeholder = false;

            public bool has_xfrm = false;
            public int64 xfrm_x = 0;
            public int64 xfrm_y = 0;
            public int64 xfrm_cx = 0;
            public int64 xfrm_cy = 0;
            public double rot_deg = 0.0;
            public string prst_geom = "rect";
            public string? pic_embed_id = null;
            public string? fill_hex = null;
            public string? stroke_hex = null;
            public double stroke_px = 0.0;
            public string? text_color_hex = null;
            public int text_font_pt = 0;
            public int text_bold = -1;
            public int text_italic = -1;
            public string? text_font_family = null;
            public int text_align = 0;
            public StringBuilder cur_text = new StringBuilder ();
            public Gee.ArrayList<Gee.ArrayList<string>>? table_rows = null;
            public Gee.ArrayList<string>? cur_row = null;
            public StringBuilder cell_text = new StringBuilder ();

            public PptxSlideState (
                Presentation pres,
                ZipEntries zip,
                Gee.HashMap<string, string> rels_map,
                Gee.HashMap<string, string> theme_colors,
                string major_font,
                string minor_font,
                double emu_scale
            ) {
                this.pres = pres;
                this.zip = zip;
                this.rels_map = rels_map;
                this.theme_colors = theme_colors;
                this.major_font = major_font;
                this.minor_font = minor_font;
                this.emu_scale = emu_scale;
            }

            public void add_item (CanvasItemModel item) {
                if (group_stack.size > 0) {
                    group_stack[group_stack.size - 1].items.add (item);
                } else {
                    items.add (item);
                }
            }

            public string? resolve_scheme_color (string? scheme_name) {
                if (scheme_name == null) return null;
                string key = scheme_name.strip ();
                if (theme_colors.has_key (key)) return theme_colors[key];
                if (key == "tx1" && theme_colors.has_key ("dk1")) return theme_colors["dk1"];
                if (key == "bg1" && theme_colors.has_key ("lt1")) return theme_colors["lt1"];
                if (key == "tx2" && theme_colors.has_key ("dk2")) return theme_colors["dk2"];
                if (key == "bg2" && theme_colors.has_key ("lt2")) return theme_colors["lt2"];
                return null;
            }

            public void reset_shape () {
                cur_text.truncate (0);
                has_xfrm = false;
                xfrm_x = 0; xfrm_y = 0; xfrm_cx = 0; xfrm_cy = 0;
                rot_deg = 0.0;
                prst_geom = "rect";
                pic_embed_id = null;
                fill_hex = null;
                stroke_hex = null;
                stroke_px = 0.0;
                text_color_hex = null;
                text_font_pt = 0;
                text_bold = -1;
                text_italic = -1;
                text_font_family = null;
                text_align = 0;
                in_txbody = false;
                in_sp_pr = false;
                in_ln = false;
                is_placeholder = false;
            }
        }

        private static string map_pptx_prst_geom (string? prst) {
            if (prst == null) return "rect";
            switch (prst.strip ()) {
                case "ellipse": return "ellipse";
                case "roundRect": return "roundrect";
                case "triangle":
                case "rtTriangle": return "triangle";
                case "diamond": return "diamond";
                case "rightArrow": return "arrow";
                case "star5":
                case "star4":
                case "star6": return "star";
                case "line":
                case "straightConnector1": return "line";
                default: return "rect";
            }
        }

        private static int map_pptx_align (string? algn) {
            if (algn == null) return 0;
            switch (algn.strip ()) {
                case "ctr": return 1;
                case "r": return 2;
                case "just": return 3;
                default: return 0;
            }
        }

        private static void transform_group_item_recursive (
            CanvasItemModel item,
            double ox,
            double oy,
            double ch_ox,
            double ch_oy,
            double sx,
            double sy
        ) {
            item.x = ox + (item.x - ch_ox) * sx;
            item.y = oy + (item.y - ch_oy) * sy;
            item.width = double.max (10.0, item.width * sx);
            item.height = double.max (10.0, item.height * sy);
            foreach (var child in item.children) {
                transform_group_item_recursive (child, ox, oy, ch_ox, ch_oy, sx, sy);
            }
        }

        private static void shift_item_x_recursive (CanvasItemModel item, double dx) {
            item.x += dx;
            foreach (var child in item.children) {
                shift_item_x_recursive (child, dx);
            }
        }

        private static void pptx_slide_start_el (
            GLib.MarkupParseContext ctx,
            string ename,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_names,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_values
        ) throws GLib.MarkupError {
            unowned PptxSlideState st = (PptxSlideState) ctx.get_user_data ();

            if (ename == "p:cSld") {
                string? nm = markup_attr (attr_names, attr_values, "name");
                if (nm != null && nm.strip () != "") st.c_sld_name = nm.strip ();
            } else if (ename == "p:bg") {
                st.in_bg = true;
            } else if (ename == "p:grpSp") {
                st.group_stack.add (new PptxGroupFrame ());
            } else if (ename == "p:grpSpPr") {
                st.in_grp_sp_pr = true;
            } else if (ename == "p:sp" || ename == "p:pic" || ename == "p:graphicFrame") {
                st.reset_shape ();
            } else if (ename == "p:ph") {
                st.is_placeholder = true;
            } else if (ename == "p:spPr") {
                st.in_sp_pr = true;
            } else if (ename == "p:xfrm") {
                st.in_gf_xfrm = true;
                string? rot_s = markup_attr (attr_names, attr_values, "rot");
                int64 rot_val = 0;
                if (rot_s != null && int64.try_parse (rot_s, out rot_val)) {
                    st.rot_deg = (double) rot_val / 60000.0;
                }
            } else if (ename == "a:xfrm") {
                string? rot_s = markup_attr (attr_names, attr_values, "rot");
                int64 rot_val = 0;
                if (rot_s != null && int64.try_parse (rot_s, out rot_val)) {
                    if (st.in_grp_sp_pr && st.group_stack.size > 0) {
                        st.group_stack[st.group_stack.size - 1].rot_deg = (double) rot_val / 60000.0;
                    } else {
                        st.rot_deg = (double) rot_val / 60000.0;
                    }
                }
            } else if (ename == "a:ln" && st.in_sp_pr) {
                st.in_ln = true;
                string? w_s = markup_attr (attr_names, attr_values, "w");
                int64 w_emu = 0;
                if (w_s != null && int64.try_parse (w_s, out w_emu) && w_emu > 0) {
                    st.stroke_px = double.max (1.0, (double) w_emu * st.emu_scale);
                } else {
                    st.stroke_px = 2.0;
                }
            } else if (ename == "a:prstGeom") {
                st.prst_geom = map_pptx_prst_geom (markup_attr (attr_names, attr_values, "prst"));
            } else if (ename == "a:tbl") {
                st.in_tbl = true;
                st.table_rows = new Gee.ArrayList<Gee.ArrayList<string>> ();
            } else if (ename == "a:tr" && st.in_tbl) {
                st.cur_row = new Gee.ArrayList<string> ();
            } else if (ename == "a:tc" && st.in_tbl) {
                st.cell_text.truncate (0);
            } else if (ename == "p:txBody") {
                st.in_txbody = true;
            } else if (ename == "a:pPr" && st.in_txbody) {
                string? algn = markup_attr (attr_names, attr_values, "algn");
                if (algn != null) st.text_align = map_pptx_align (algn);
            } else if (ename == "a:rPr" && (st.in_txbody || st.in_tbl)) {
                st.in_rpr = true;
                string? sz_attr = markup_attr (attr_names, attr_values, "sz");
                int sz_val = 0;
                if (sz_attr != null && int.try_parse (sz_attr, out sz_val) && sz_val >= 400 && st.text_font_pt == 0) {
                    st.text_font_pt = (sz_val / 100).clamp (6, 200);
                }
                string? b_attr = markup_attr (attr_names, attr_values, "b");
                if (b_attr != null && st.text_bold < 0) st.text_bold = (b_attr == "1" || b_attr == "true") ? 1 : 0;
                string? i_attr = markup_attr (attr_names, attr_values, "i");
                if (i_attr != null && st.text_italic < 0) st.text_italic = (i_attr == "1" || i_attr == "true") ? 1 : 0;
            } else if (ename == "a:latin" && st.in_rpr && st.text_font_family == null) {
                string? tf = markup_attr (attr_names, attr_values, "typeface");
                if (tf != null && tf.strip () != "") {
                    string t = tf.strip ();
                    if (t == "+mj-lt") t = st.major_font;
                    else if (t == "+mn-lt") t = st.minor_font;
                    st.text_font_family = t;
                }
            } else if (ename == "a:t") {
                st.in_t = true;
            } else if (ename == "a:br" && (st.in_txbody || st.in_tbl)) {
                if (st.in_tbl) st.cell_text.append_c ('\n');
                else st.cur_text.append_c ('\n');
            } else if (ename == "a:off") {
                string? ax = markup_attr (attr_names, attr_values, "x");
                string? ay = markup_attr (attr_names, attr_values, "y");
                int64 vx = 0, vy = 0;
                if (ax != null) int64.try_parse (ax, out vx);
                if (ay != null) int64.try_parse (ay, out vy);
                if (st.in_grp_sp_pr && st.group_stack.size > 0) {
                    st.group_stack[st.group_stack.size - 1].off_x = vx;
                    st.group_stack[st.group_stack.size - 1].off_y = vy;
                } else {
                    st.xfrm_x = vx;
                    st.xfrm_y = vy;
                    st.has_xfrm = true;
                }
            } else if (ename == "a:ext") {
                string? acx = markup_attr (attr_names, attr_values, "cx");
                string? acy = markup_attr (attr_names, attr_values, "cy");
                int64 vcx = 0, vcy = 0;
                if (acx != null) int64.try_parse (acx, out vcx);
                if (acy != null) int64.try_parse (acy, out vcy);
                if (st.in_grp_sp_pr && st.group_stack.size > 0) {
                    st.group_stack[st.group_stack.size - 1].ext_cx = vcx;
                    st.group_stack[st.group_stack.size - 1].ext_cy = vcy;
                } else if (st.in_sp_pr || st.in_gf_xfrm) {
                    st.xfrm_cx = vcx;
                    st.xfrm_cy = vcy;
                    st.has_xfrm = true;
                }
            } else if (ename == "a:chOff" && st.in_grp_sp_pr && st.group_stack.size > 0) {
                string? ax = markup_attr (attr_names, attr_values, "x");
                string? ay = markup_attr (attr_names, attr_values, "y");
                if (ax != null) int64.try_parse (ax, out st.group_stack[st.group_stack.size - 1].ch_off_x);
                if (ay != null) int64.try_parse (ay, out st.group_stack[st.group_stack.size - 1].ch_off_y);
            } else if (ename == "a:chExt" && st.in_grp_sp_pr && st.group_stack.size > 0) {
                string? acx = markup_attr (attr_names, attr_values, "cx");
                string? acy = markup_attr (attr_names, attr_values, "cy");
                if (acx != null) int64.try_parse (acx, out st.group_stack[st.group_stack.size - 1].ch_ext_cx);
                if (acy != null) int64.try_parse (acy, out st.group_stack[st.group_stack.size - 1].ch_ext_cy);
            } else if (ename == "a:blip") {
                st.pic_embed_id = markup_attr (attr_names, attr_values, "r:embed");
            } else if (ename == "a:srgbClr" || ename == "a:schemeClr") {
                string? val = (ename == "a:srgbClr")
                    ? markup_attr (attr_names, attr_values, "val")
                    : st.resolve_scheme_color (markup_attr (attr_names, attr_values, "val"));
                if (val != null && val.length >= 6) {
                    string hex = val.substring (0, 6).up ();
                    if (st.in_bg) {
                        st.bg_hex = "#" + hex;
                    } else if (st.in_rpr || st.in_txbody || st.in_tbl) {
                        if (st.text_color_hex == null) st.text_color_hex = hex;
                    } else if (st.in_ln) {
                        if (st.stroke_hex == null) st.stroke_hex = hex;
                    } else if (st.in_sp_pr && st.fill_hex == null) {
                        st.fill_hex = hex;
                    }
                }
            }
        }

        private static void pptx_slide_text_el (GLib.MarkupParseContext ctx, string text, size_t len) throws GLib.MarkupError {
            unowned PptxSlideState st = (PptxSlideState) ctx.get_user_data ();
            if (!st.in_t) return;
            if (st.in_tbl) {
                st.cell_text.append (text);
            } else {
                st.cur_text.append (text);
            }
        }

        private static void pptx_slide_end_el (GLib.MarkupParseContext ctx, string ename) throws GLib.MarkupError {
            unowned PptxSlideState st = (PptxSlideState) ctx.get_user_data ();

            if (ename == "a:t") {
                st.in_t = false;
            } else if (ename == "a:rPr") {
                st.in_rpr = false;
            } else if (ename == "p:txBody") {
                st.in_txbody = false;
            } else if (ename == "p:bg") {
                st.in_bg = false;
            } else if (ename == "p:grpSpPr") {
                st.in_grp_sp_pr = false;
            } else if (ename == "a:ln") {
                st.in_ln = false;
            } else if (ename == "p:spPr") {
                st.in_sp_pr = false;
            } else if (ename == "p:xfrm") {
                st.in_gf_xfrm = false;
            } else if (ename == "a:p" && !st.in_tbl && st.cur_text.len > 0) {
                st.cur_text.append_c ('\n');
            } else if (ename == "a:p" && st.in_tbl && st.cell_text.len > 0) {
                st.cell_text.append_c ('\n');
            } else if (ename == "a:tc" && st.in_tbl) {
                if (st.cur_row != null) st.cur_row.add (st.cell_text.str.strip ());
                st.cell_text.truncate (0);
            } else if (ename == "a:tr" && st.in_tbl) {
                if (st.table_rows != null && st.cur_row != null && st.cur_row.size > 0) {
                    st.table_rows.add (st.cur_row);
                }
                st.cur_row = null;
            } else if (ename == "a:tbl") {
                if (st.table_rows != null && st.table_rows.size > 0) {
                    var item = new CanvasItemModel (CanvasItemType.TABLE);
                    item.x = st.has_xfrm ? ((double) st.xfrm_x * st.emu_scale) : 120.0;
                    item.y = st.has_xfrm ? ((double) st.xfrm_y * st.emu_scale) : 200.0;
                    item.width = st.has_xfrm ? double.max (120.0, (double) st.xfrm_cx * st.emu_scale) : 1400.0;
                    item.height = st.has_xfrm ? double.max (80.0, (double) st.xfrm_cy * st.emu_scale) : 400.0;
                    item.rotation_deg = st.rot_deg;
                    item.table_json = table_rows_to_json (st.table_rows);
                    item.color = (st.text_color_hex != null) ? ("#" + st.text_color_hex) : "#1E1F24";
                    item.font_size = (st.text_font_pt > 0) ? st.text_font_pt : 18;
                    if (st.text_font_family != null) item.font_family = st.text_font_family;
                    st.add_item (item);
                }
                st.table_rows = null;
                st.in_tbl = false;
            } else if (ename == "p:sp") {
                double vx = st.has_xfrm ? ((double) st.xfrm_x * st.emu_scale) : 120.0;
                double vy = st.has_xfrm ? ((double) st.xfrm_y * st.emu_scale) : (180.0 + st.shape_idx * 320.0);
                double vw = st.has_xfrm ? double.max (40.0, (double) st.xfrm_cx * st.emu_scale) : 2200.0;
                double vh = st.has_xfrm ? double.max (40.0, (double) st.xfrm_cy * st.emu_scale) : 280.0;
                string body = st.cur_text.str.strip ();
                if (st.has_xfrm && st.fill_hex != null) {
                    var shape = new CanvasItemModel (CanvasItemType.SHAPE);
                    shape.x = vx; shape.y = vy; shape.width = vw; shape.height = vh;
                    shape.rotation_deg = st.rot_deg;
                    shape.shape_kind = st.prst_geom;
                    shape.background_color = "#" + st.fill_hex;
                    if (st.prst_geom == "roundrect") shape.border_radius = 16;
                    if (st.stroke_hex != null) {
                        shape.stroke_color = "#" + st.stroke_hex;
                        shape.stroke_width = st.stroke_px;
                    }
                    st.add_item (shape);
                }
                if (body.length > 0) {
                    var item = new CanvasItemModel (CanvasItemType.TEXT);
                    item.x = vx; item.y = vy; item.width = vw; item.height = vh;
                    item.rotation_deg = st.rot_deg;
                    item.text = body;
                    item.color = (st.text_color_hex != null) ? ("#" + st.text_color_hex) : "#1E1F24";
                    item.font_size = (st.text_font_pt > 0) ? st.text_font_pt : ((st.shape_idx == 0) ? 34 : 22);
                    item.justification = st.text_align;
                    if (st.text_font_family != null) item.font_family = st.text_font_family;
                    if (st.text_bold == 1 && st.text_italic == 1) item.font_style = "Bold Italic";
                    else if (st.text_bold == 1) item.font_style = "Bold";
                    else if (st.text_italic == 1) item.font_style = "Italic";
                    st.add_item (item);
                    st.shape_idx++;
                }
            } else if (ename == "p:pic") {
                if (st.pic_embed_id != null && st.rels_map.has_key (st.pic_embed_id)) {
                    string media_key = st.rels_map[st.pic_embed_id];
                    if (st.zip.map.has_key (media_key)) {
                        var asset = st.pres.assets.add_bytes (st.zip.map[media_key], ext_from_name (media_key));
                        if (asset != null) {
                            var img = new CanvasItemModel (CanvasItemType.IMAGE);
                            img.x = st.has_xfrm ? ((double) st.xfrm_x * st.emu_scale) : 100.0;
                            img.y = st.has_xfrm ? ((double) st.xfrm_y * st.emu_scale) : 100.0;
                            img.width = st.has_xfrm ? double.max (40.0, (double) st.xfrm_cx * st.emu_scale) : 800.0;
                            img.height = st.has_xfrm ? double.max (40.0, (double) st.xfrm_cy * st.emu_scale) : 600.0;
                            img.rotation_deg = st.rot_deg;
                            img.asset_id = asset.id;
                            st.add_item (img);
                        }
                    }
                }
            } else if (ename == "p:grpSp") {
                if (st.group_stack.size > 0) {
                    var gf = st.group_stack.remove_at (st.group_stack.size - 1);
                    if (gf.items.size > 0) {
                        double sx = (gf.ch_ext_cx > 0 && gf.ext_cx > 0) ? ((double) gf.ext_cx / (double) gf.ch_ext_cx) : 1.0;
                        double sy = (gf.ch_ext_cy > 0 && gf.ext_cy > 0) ? ((double) gf.ext_cy / (double) gf.ch_ext_cy) : 1.0;
                        double ox = (double) gf.off_x * st.emu_scale;
                        double oy = (double) gf.off_y * st.emu_scale;
                        double ch_ox = (double) gf.ch_off_x * st.emu_scale;
                        double ch_oy = (double) gf.ch_off_y * st.emu_scale;

                        double gx1 = double.MAX, gy1 = double.MAX, gx2 = -double.MAX, gy2 = -double.MAX;
                        foreach (var ch in gf.items) {
                            transform_group_item_recursive (ch, ox, oy, ch_ox, ch_oy, sx, sy);
                            if (ch.x < gx1) gx1 = ch.x;
                            if (ch.y < gy1) gy1 = ch.y;
                            if (ch.x + ch.width > gx2) gx2 = ch.x + ch.width;
                            if (ch.y + ch.height > gy2) gy2 = ch.y + ch.height;
                        }
                        var grp = new CanvasItemModel (CanvasItemType.GROUP);
                        grp.x = (gf.ext_cx > 0) ? ox : gx1;
                        grp.y = (gf.ext_cy > 0) ? oy : gy1;
                        grp.width = (gf.ext_cx > 0) ? ((double) gf.ext_cx * st.emu_scale) : double.max (40.0, gx2 - gx1);
                        grp.height = (gf.ext_cy > 0) ? ((double) gf.ext_cy * st.emu_scale) : double.max (40.0, gy2 - gy1);
                        grp.rotation_deg = gf.rot_deg;
                        foreach (var ch in gf.items) grp.children.add (ch);
                        st.add_item (grp);
                    }
                }
            }
        }

        private static PptxRelsState parse_pptx_rels (ZipEntries zip, string rels_key, string base_dir) {
            var rst = new PptxRelsState (base_dir);
            if (zip.map.has_key (rels_key)) {
                var rparser = GLib.MarkupParser () {
                    start_element = pptx_rels_start_el
                };
                run_markup (bytes_to_string (zip.map[rels_key]), rparser, rst);
            }
            return rst;
        }

        private static PptxSlideState parse_pptx_xml_tree (
            string xml,
            Presentation pres,
            ZipEntries zip,
            Gee.HashMap<string, string> rels_map,
            Gee.HashMap<string, string> theme_colors,
            string major_font,
            string minor_font,
            double emu_scale,
            double min_x
        ) {
            var st = new PptxSlideState (pres, zip, rels_map, theme_colors, major_font, minor_font, emu_scale);
            var parser = GLib.MarkupParser () {
                start_element = pptx_slide_start_el,
                end_element = pptx_slide_end_el,
                text = pptx_slide_text_el
            };
            run_markup (xml, parser, st);
            foreach (var item in st.items) {
                shift_item_x_recursive (item, min_x);
            }
            return st;
        }

        public static Presentation import_pptx (GLib.File file) throws GLib.Error {
            var zip = read_zip_safe (file);
            var pres = new Presentation (EngineKind.CANVAS);
            pres.slides.clear ();
            pres.title = strip_ext (file.get_basename () ?? "Presentation");
            pres.suggested_filename = pres.title + ".belfalas";
            pres.save_file = null;

            var sz_state = new PptxPresSizeState ();
            if (zip.map.has_key ("ppt/presentation.xml")) {
                var pparser = GLib.MarkupParser () {
                    start_element = pptx_pres_start_el
                };
                run_markup (bytes_to_string (zip.map["ppt/presentation.xml"]), pparser, sz_state);
                if (sz_state.found) {
                    pres.aspect_ratio = aspect_ratio_from_dims (sz_state.emu_w, sz_state.emu_h);
                }
            }
            double emu_scale = 1500.0 / sz_state.emu_h;
            double min_x = pres.aspect_ratio.min_x ();

            // Parse theme (theme1.xml or first theme*.xml)
            var theme_state = new PptxThemeState ();
            string? theme_key = zip.map.has_key ("ppt/theme/theme1.xml") ? "ppt/theme/theme1.xml" : null;
            if (theme_key == null) {
                foreach (string k in zip.map.keys) {
                    if (k.has_prefix ("ppt/theme/theme") && k.has_suffix (".xml")) {
                        theme_key = k;
                        break;
                    }
                }
            }
            if (theme_key != null) {
                var tparser = GLib.MarkupParser () {
                    start_element = pptx_theme_start_el,
                    end_element = pptx_theme_end_el
                };
                run_markup (bytes_to_string (zip.map[theme_key]), tparser, theme_state);
            }

            // Parse Slide Masters
            var master_keys = new Gee.ArrayList<string> ();
            foreach (string k in zip.map.keys) {
                if (k.has_prefix ("ppt/slideMasters/slideMaster") && k.has_suffix (".xml")) {
                    master_keys.add (k);
                }
            }
            master_keys.sort ((a, b) => extract_slide_num (a) - extract_slide_num (b));
            foreach (string mk in master_keys) {
                string rels_k = "ppt/slideMasters/_rels/" + Path.get_basename (mk) + ".rels";
                var rstate = parse_pptx_rels (zip, rels_k, "ppt/slideMasters");
                var st = parse_pptx_xml_tree (
                    bytes_to_string (zip.map[mk]), pres, zip, rstate.rels_map,
                    theme_state.colors, theme_state.major_font, theme_state.minor_font, emu_scale, min_x
                );
                var master = new SlideMasterModel ();
                master.id = mk;
                master.name = (st.c_sld_name != "") ? st.c_sld_name : strip_ext (Path.get_basename (mk));
                master.background_hex = st.bg_hex ?? (theme_state.colors.has_key ("lt1") ? ("#" + theme_state.colors["lt1"]) : "#FFFFFF");
                master.accent_hex = theme_state.colors.has_key ("accent1") ? ("#" + theme_state.colors["accent1"]) : "#3584E4";
                master.title_font = theme_state.major_font;
                master.body_font = theme_state.minor_font;
                foreach (var it in st.items) {
                    // Only keep non-placeholder master graphics/items
                    if (it.item_type != CanvasItemType.TEXT || it.text.strip () != "") {
                        master.items.add (it);
                    }
                }
                pres.masters.add (master);
            }

            // Parse Slide Layouts
            var layout_keys = new Gee.ArrayList<string> ();
            foreach (string k in zip.map.keys) {
                if (k.has_prefix ("ppt/slideLayouts/slideLayout") && k.has_suffix (".xml")) {
                    layout_keys.add (k);
                }
            }
            layout_keys.sort ((a, b) => extract_slide_num (a) - extract_slide_num (b));
            foreach (string lk in layout_keys) {
                string rels_k = "ppt/slideLayouts/_rels/" + Path.get_basename (lk) + ".rels";
                var rstate = parse_pptx_rels (zip, rels_k, "ppt/slideLayouts");
                var st = parse_pptx_xml_tree (
                    bytes_to_string (zip.map[lk]), pres, zip, rstate.rels_map,
                    theme_state.colors, theme_state.major_font, theme_state.minor_font, emu_scale, min_x
                );
                var layout = new CustomLayoutModel ();
                layout.id = lk;
                layout.name = (st.c_sld_name != "") ? st.c_sld_name : strip_ext (Path.get_basename (lk));
                layout.master_id = rstate.master_target ?? (pres.masters.size > 0 ? pres.masters[0].id : "");
                foreach (var it in st.items) {
                    layout.placeholders.add (it);
                }
                pres.custom_layouts.add (layout);
            }

            // Parse Slides
            var slide_keys = new Gee.ArrayList<string> ();
            foreach (string k in zip.map.keys) {
                if (k.has_prefix ("ppt/slides/slide") && k.has_suffix (".xml")) {
                    slide_keys.add (k);
                }
            }
            slide_keys.sort ((a, b) => extract_slide_num (a) - extract_slide_num (b));

            foreach (string skey in slide_keys) {
                string slide_base = Path.get_basename (skey);
                string rels_key = "ppt/slides/_rels/" + slide_base + ".rels";
                var rstate = parse_pptx_rels (zip, rels_key, "ppt/slides");

                var st = parse_pptx_xml_tree (
                    bytes_to_string (zip.map[skey]), pres, zip, rstate.rels_map,
                    theme_state.colors, theme_state.major_font, theme_state.minor_font, emu_scale, min_x
                );

                var slide = new SlideModel ();
                if (rstate.layout_target != null) {
                    slide.layout_id = rstate.layout_target;
                    var lay = pres.find_layout_by_id (slide.layout_id);
                    if (lay != null) slide.master_id = lay.master_id;
                }
                var master = pres.find_master_by_id (slide.master_id);
                slide.background_color = st.bg_hex ?? (master != null ? master.background_hex : "#FFFFFF");

                if (rstate.notes_target != null && zip.map.has_key (rstate.notes_target)) {
                    slide.notes = parse_pptx_notes_xml (bytes_to_string (zip.map[rstate.notes_target]));
                }
                foreach (var item in st.items) {
                    slide.items.add (item);
                }
                pres.slides.add (slide);
            }

            if (pres.slides.size == 0) {
                pres.slides.add (new SlideModel ());
            }
            return pres;
        }

        private class PptxNotesState : GLib.Object {
            public StringBuilder sb = new StringBuilder ();
            public bool in_txbody = false;
            public bool in_t = false;
            public bool in_sp = false;
            public bool is_sldnum = false;
        }

        private static void pptx_notes_start_el (
            GLib.MarkupParseContext ctx,
            string ename,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_names,
            [CCode (array_length = false, array_null_terminated = true)] string[] attr_values
        ) throws GLib.MarkupError {
            unowned PptxNotesState st = (PptxNotesState) ctx.get_user_data ();
            if (ename == "p:sp") {
                st.in_sp = true;
                st.is_sldnum = false;
            } else if (ename == "p:ph" && st.in_sp) {
                for (int i = 0; attr_names[i] != null; i++) {
                    if (attr_names[i] == "type" && attr_values[i] == "sldNum") {
                        st.is_sldnum = true;
                    }
                }
            } else if (ename == "p:txBody") {
                st.in_txbody = true;
            } else if (ename == "a:t" && st.in_txbody && !st.is_sldnum) {
                st.in_t = true;
            } else if (ename == "a:br" && st.in_txbody && !st.is_sldnum) {
                st.sb.append_c ('\n');
            }
        }

        private static void pptx_notes_text_el (GLib.MarkupParseContext ctx, string text, size_t len) throws GLib.MarkupError {
            unowned PptxNotesState st = (PptxNotesState) ctx.get_user_data ();
            if (st.in_t && !st.is_sldnum) st.sb.append (text);
        }

        private static void pptx_notes_end_el (GLib.MarkupParseContext ctx, string ename) throws GLib.MarkupError {
            unowned PptxNotesState st = (PptxNotesState) ctx.get_user_data ();
            if (ename == "a:t") st.in_t = false;
            else if (ename == "p:txBody") st.in_txbody = false;
            else if (ename == "p:sp") {
                st.in_sp = false;
                st.is_sldnum = false;
            } else if (ename == "a:p" && st.in_txbody && !st.is_sldnum && st.sb.len > 0) st.sb.append_c ('\n');
        }

        private static string parse_pptx_notes_xml (string xml) {
            var st = new PptxNotesState ();
            var parser = GLib.MarkupParser () {
                start_element = pptx_notes_start_el,
                end_element = pptx_notes_end_el,
                text = pptx_notes_text_el
            };
            run_markup (xml, parser, st);
            return st.sb.str.strip ();
        }

        public static void export_pptx (Presentation pres, GLib.File dest) throws GLib.Error {
            var entries = new Gee.HashMap<string, GLib.Bytes> ();
            var order = new Gee.ArrayList<string> ();

            Gee.ArrayList<Gee.ArrayList<string>>? non_canvas_slides = null;
            int slide_count;
            if (pres.engine == EngineKind.CANVAS) {
                slide_count = int.max (1, pres.slides.size);
            } else {
                non_canvas_slides = extract_slides_text (pres);
                slide_count = int.max (1, non_canvas_slides.size);
            }

            var ct = new StringBuilder ();
            ct.append ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">\n");
            ct.append ("<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>\n");
            ct.append ("<Default Extension=\"xml\" ContentType=\"application/xml\"/>\n");
            ct.append ("<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>\n");
            ct.append ("<Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/>\n");
            ct.append ("<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>\n");
            ct.append ("<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>\n");
            for (int i = 1; i <= slide_count; i++) {
                ct.append_printf ("<Override PartName=\"/ppt/slides/slide%d.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>\n", i);
            }
            ct.append ("</Types>\n");

            order.add ("[Content_Types].xml");
            entries["[Content_Types].xml"] = new GLib.Bytes (ct.str.data);

            order.add ("_rels/.rels");
            entries["_rels/.rels"] = new GLib.Bytes ("""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
</Relationships>""".data);

            var pres_xml = new StringBuilder ();
            pres_xml.append ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<p:presentation xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\">\n<p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst>\n<p:sldIdLst>\n");
            var pres_rels = new StringBuilder ();
            pres_rels.append ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\n<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"slideMasters/slideMaster1.xml\"/>\n");

            for (int i = 1; i <= slide_count; i++) {
                pres_xml.append_printf ("<p:sldId id=\"%d\" r:id=\"rId%d\"/>\n", 255 + i, i + 1);
                pres_rels.append_printf ("<Relationship Id=\"rId%d\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide%d.xml\"/>\n", i + 1, i);
            }
            int64 sld_cy = 6858000;
            int64 sld_cx = (int64) Math.round ((double) sld_cy * pres.aspect_ratio.to_double ());
            pres_xml.append_printf ("</p:sldIdLst><p:sldSz cx=\"%lld\" cy=\"%lld\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>", sld_cx, sld_cy);
            pres_rels.append ("</Relationships>");

            order.add ("ppt/presentation.xml");
            entries["ppt/presentation.xml"] = new GLib.Bytes (pres_xml.str.data);
            order.add ("ppt/_rels/presentation.xml.rels");
            entries["ppt/_rels/presentation.xml.rels"] = new GLib.Bytes (pres_rels.str.data);

            order.add ("ppt/slideMasters/slideMaster1.xml");
            entries["ppt/slideMasters/slideMaster1.xml"] = new GLib.Bytes ("""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sldMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld><p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>""".data);
            order.add ("ppt/slideMasters/_rels/slideMaster1.xml.rels");
            entries["ppt/slideMasters/_rels/slideMaster1.xml.rels"] = new GLib.Bytes ("""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/></Relationships>""".data);
            order.add ("ppt/slideLayouts/slideLayout1.xml");
            entries["ppt/slideLayouts/slideLayout1.xml"] = new GLib.Bytes ("""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sldLayout xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" type="blank"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld></p:sldLayout>""".data);
            order.add ("ppt/slideLayouts/_rels/slideLayout1.xml.rels");
            entries["ppt/slideLayouts/_rels/slideLayout1.xml.rels"] = new GLib.Bytes ("""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/></Relationships>""".data);
            order.add ("ppt/theme/theme1.xml");
            entries["ppt/theme/theme1.xml"] = new GLib.Bytes ("""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Belfalas"><a:themeElements><a:clrScheme name="Belfalas"><a:dk1><a:srgbClr val="1E1F24"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="2E3440"/></a:dk2><a:lt2><a:srgbClr val="ECEFF4"/></a:lt2><a:accent1><a:srgbClr val="3584E4"/></a:accent1><a:accent2><a:srgbClr val="33D17A"/></a:accent2><a:accent3><a:srgbClr val="F6D32D"/></a:accent3><a:accent4><a:srgbClr val="FF7800"/></a:accent4><a:accent5><a:srgbClr val="9141AC"/></a:accent5><a:accent6><a:srgbClr val="E01B24"/></a:accent6><a:hlink><a:srgbClr val="3584E4"/></a:hlink><a:folHlink><a:srgbClr val="9141AC"/></a:folHlink></a:clrScheme><a:fontScheme name="Belfalas"><a:majorFont><a:latin typeface="Sans"/></a:majorFont><a:minorFont><a:latin typeface="Sans"/></a:minorFont></a:fontScheme><a:fmtScheme name="Belfalas"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>""".data);

            var media_map = new Gee.HashMap<string, string> ();
            var media_exts = new Gee.HashSet<string> ();
            var notes_overrides = new StringBuilder ();
            int media_counter = 1;
            double emu_scale = 6858000.0 / 1500.0;
            double min_x = pres.aspect_ratio.min_x ();

            for (int i = 0; i < slide_count; i++) {
                var sxml = new StringBuilder ();
                sxml.append ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<p:sld xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"><p:cSld>");
                if (pres.engine == EngineKind.CANVAS && i < pres.slides.size) {
                    string bg_hex = hex6 (pres.slides[i].background_color, "FFFFFF");
                    sxml.append_printf ("<p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"%s\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>", bg_hex);
                }
                sxml.append ("<p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>\n");
                var slide_rels = new StringBuilder ();
                slide_rels.append ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>");
                int next_rid = 2;

                if (pres.engine == EngineKind.CANVAS && i < pres.slides.size) {
                    int sp_id = 2;
                    foreach (var item in pres.slides[i].items) {
                        int64 ex = (int64) ((item.x - min_x) * emu_scale);
                        int64 ey = (int64) (item.y * emu_scale);
                        int64 ew = (int64) double.max (12700.0, item.width * emu_scale);
                        int64 eh = (int64) double.max (12700.0, item.height * emu_scale);
                        int64 rot_val = (int64) Math.round (item.rotation_deg * 60000.0);
                        string xfrm_open = (rot_val != 0) ? "<a:xfrm rot=\"%lld\">".printf (rot_val) : "<a:xfrm>";

                        if (item.item_type == CanvasItemType.TEXT) {
                            string[] lines = item.text.split ("\n");
                            var paras = new StringBuilder ();
                            string algn = pptx_align (item.justification);
                            string anchor = (item.vertical_align == 1) ? "ctr" : ((item.vertical_align == 2) ? "b" : "t");
                            string fhex = hex6 (item.color, "1E1F24");
                            string fstyle = item.font_style.down ();
                            string bold_attr = fstyle.contains ("bold") ? " b=\"1\"" : "";
                            string italic_attr = (fstyle.contains ("italic") || fstyle.contains ("oblique")) ? " i=\"1\"" : "";
                            string esc_font = GLib.Markup.escape_text (item.font_family);
                            foreach (string line in lines) {
                                paras.append_printf ("<a:p><a:pPr algn=\"%s\"/><a:r><a:rPr sz=\"%d\"%s%s><a:solidFill><a:srgbClr val=\"%s\"/></a:solidFill><a:latin typeface=\"%s\"/></a:rPr><a:t>%s</a:t></a:r></a:p>",
                                    algn, item.font_size * 100, bold_attr, italic_attr, fhex, esc_font, GLib.Markup.escape_text (line));
                            }
                            if (lines.length == 0) {
                                paras.append_printf ("<a:p><a:pPr algn=\"%s\"/><a:r><a:rPr sz=\"%d\"%s%s><a:solidFill><a:srgbClr val=\"%s\"/></a:solidFill><a:latin typeface=\"%s\"/></a:rPr><a:t></a:t></a:r></a:p>",
                                    algn, item.font_size * 100, bold_attr, italic_attr, fhex, esc_font);
                            }
                            sxml.append_printf ("<p:sp><p:nvSpPr><p:cNvPr id=\"%d\" name=\"Text%d\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr>%s<a:off x=\"%lld\" y=\"%lld\"/><a:ext cx=\"%lld\" cy=\"%lld\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr wrap=\"square\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" anchor=\"%s\"/><a:lstStyle/>%s</p:txBody></p:sp>\n",
                                sp_id, sp_id, xfrm_open, ex, ey, ew, eh, anchor, paras.str);
                            sp_id++;
                        } else if (item.item_type == CanvasItemType.SHAPE) {
                            string prst = pptx_prst_for_shape (item);
                            string fill_hex = hex6 (item.background_color, "3584E4");
                            string ln_xml = "";
                            if (item.stroke_width > 0.0 && item.stroke_color.strip () != "") {
                                int64 ln_w = (int64) Math.round (item.stroke_width * 12700.0);
                                ln_xml = "<a:ln w=\"%lld\"><a:solidFill><a:srgbClr val=\"%s\"/></a:solidFill></a:ln>".printf (
                                    ln_w, hex6 (item.stroke_color, "1E1F24")
                                );
                            }
                            string fill_xml = (prst == "line") ? "<a:noFill/>" : "<a:solidFill><a:srgbClr val=\"%s\"/></a:solidFill>".printf (fill_hex);
                            sxml.append_printf ("<p:sp><p:nvSpPr><p:cNvPr id=\"%d\" name=\"Shape%d\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>%s<a:off x=\"%lld\" y=\"%lld\"/><a:ext cx=\"%lld\" cy=\"%lld\"/></a:xfrm><a:prstGeom prst=\"%s\"><a:avLst/></a:prstGeom>%s%s</p:spPr></p:sp>\n",
                                sp_id, sp_id, xfrm_open, ex, ey, ew, eh, prst, fill_xml, ln_xml);
                            sp_id++;
                        } else if (item.item_type == CanvasItemType.IMAGE) {
                            var asset = pres.assets.get_by_id (item.asset_id);
                            if (asset != null) {
                                string mpath;
                                if (media_map.has_key (asset.id)) {
                                    mpath = media_map[asset.id];
                                } else {
                                    string ext = ext_from_name (asset.filename);
                                    mpath = "ppt/media/image%d.%s".printf (media_counter++, ext);
                                    media_map[asset.id] = mpath;
                                    media_exts.add (ext);
                                    order.add (mpath);
                                    entries[mpath] = asset.data;
                                }
                                string rid = "rId%d".printf (next_rid++);
                                slide_rels.append_printf ("<Relationship Id=\"%s\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/%s\"/>",
                                    rid, Path.get_basename (mpath));
                                sxml.append_printf ("<p:pic><p:nvPicPr><p:cNvPr id=\"%d\" name=\"Image%d\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"%s\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x=\"%lld\" y=\"%lld\"/><a:ext cx=\"%lld\" cy=\"%lld\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>\n",
                                    sp_id, sp_id, rid, ex, ey, ew, eh);
                                sp_id++;
                            }
                        }
                    }
                } else if (non_canvas_slides != null && i < non_canvas_slides.size) {
                    var texts = non_canvas_slides[i];
                    int sp_id = 2;
                    int64 cur_y = 600000;
                    for (int t_idx = 0; t_idx < texts.size; t_idx++) {
                        string txt_block = texts[t_idx];
                        if (txt_block.strip ().length == 0) continue;
                        int font_sz = (t_idx == 0) ? 3600 : 2000;
                        int64 box_h = (t_idx == 0) ? 900000 : 4800000;
                        var paras = new StringBuilder ();
                        foreach (string line in txt_block.split ("\n")) {
                            paras.append_printf ("<a:p><a:pPr algn=\"l\"/><a:r><a:rPr sz=\"%d\"><a:solidFill><a:srgbClr val=\"1E1F24\"/></a:solidFill></a:rPr><a:t>%s</a:t></a:r></a:p>",
                                font_sz, GLib.Markup.escape_text (line));
                        }
                        sxml.append_printf ("<p:sp><p:nvSpPr><p:cNvPr id=\"%d\" name=\"Text%d\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"800000\" y=\"%lld\"/><a:ext cx=\"10592000\" cy=\"%lld\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/>%s</p:txBody></p:sp>\n",
                            sp_id, sp_id, cur_y, box_h, paras.str);
                        sp_id++;
                        cur_y += box_h + 200000;
                    }
                }
                if (pres.engine == EngineKind.CANVAS && i < pres.slides.size && pres.slides[i].notes.strip ().length > 0) {
                    string n_rid = "rId%d".printf (next_rid++);
                    slide_rels.append_printf ("<Relationship Id=\"%s\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide\" Target=\"../notesSlides/notesSlide%d.xml\"/>",
                        n_rid, i + 1);
                    var nparas = new StringBuilder ();
                    foreach (string nline in pres.slides[i].notes.split ("\n")) {
                        nparas.append_printf ("<a:p><a:r><a:rPr sz=\"1200\"/><a:t>%s</a:t></a:r></a:p>", GLib.Markup.escape_text (nline));
                    }
                    string nxml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<p:notes xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/><p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Notes\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"body\" idx=\"1\"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>" + nparas.str + "</p:txBody></p:sp></p:spTree></p:cSld></p:notes>";
                    string npath = "ppt/notesSlides/notesSlide%d.xml".printf (i + 1);
                    order.add (npath);
                    entries[npath] = new GLib.Bytes (nxml.data);
                    string nrels_path = "ppt/notesSlides/_rels/notesSlide%d.xml.rels".printf (i + 1);
                    string nrels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"../slides/slide%d.xml\"/></Relationships>".printf (i + 1);
                    order.add (nrels_path);
                    entries[nrels_path] = new GLib.Bytes (nrels.data);
                    notes_overrides.append_printf ("<Override PartName=\"/ppt/notesSlides/notesSlide%d.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml\"/>\n", i + 1);
                }
                sxml.append ("</p:spTree></p:cSld></p:sld>");
                slide_rels.append ("</Relationships>");
                string path = "ppt/slides/slide%d.xml".printf (i + 1);
                order.add (path);
                entries[path] = new GLib.Bytes (sxml.str.data);
                string rels_path = "ppt/slides/_rels/slide%d.xml.rels".printf (i + 1);
                order.add (rels_path);
                entries[rels_path] = new GLib.Bytes (slide_rels.str.data);
            }

            if (media_exts.size > 0 || notes_overrides.len > 0) {
                var ct_extra = new StringBuilder ();
                foreach (string ext in media_exts) {
                    string mime_t = (ext == "jpg" || ext == "jpeg") ? "image/jpeg"
                        : (ext == "webp") ? "image/webp"
                        : (ext == "svg") ? "image/svg+xml"
                        : (ext == "gif") ? "image/gif"
                        : "image/png";
                    ct_extra.append_printf ("<Default Extension=\"%s\" ContentType=\"%s\"/>\n", ext, mime_t);
                }
                ct_extra.append (notes_overrides.str);
                string ct_str = bytes_to_string (entries["[Content_Types].xml"]).replace ("</Types>", ct_extra.str + "</Types>");
                entries["[Content_Types].xml"] = new GLib.Bytes (ct_str.data);
            }

            write_zip_entries (dest, order, entries);
        }

        // ==================== KEYNOTE (.key) IMPORT & EXPORT ====================

        public static Presentation import_keynote (GLib.File file) throws GLib.Error {
            var zip = read_zip_safe (file);
            var pres = new Presentation (EngineKind.CANVAS);
            pres.slides.clear ();
            pres.title = strip_ext (file.get_basename () ?? "Keynote Presentation");
            pres.suggested_filename = pres.title + ".belfalas";
            pres.save_file = null;

            // Prefer QuickLook/Preview.pdf if present (works for both Keynote '09 and modern IWA bundles!)
            var pdf_bytes = zip.map["QuickLook/Preview.pdf"];
            if (pdf_bytes != null) {
                var doc = new Poppler.Document.from_bytes (pdf_bytes, null);
                int n_pages = doc.get_n_pages ();
                for (int i = 0; i < n_pages; i++) {
                    var page = doc.get_page (i);
                    double pw, ph;
                    page.get_size (out pw, out ph);
                    int w = 1280;
                    int h = (int) double.max (480.0, (1280.0 * (ph / pw)));
                    var surf = new Cairo.ImageSurface (Cairo.Format.ARGB32, w, h);
                    var cr = new Cairo.Context (surf);
                    cr.set_source_rgb (1.0, 1.0, 1.0);
                    cr.paint ();
                    cr.scale ((double) w / pw, (double) h / ph);
                    page.render (cr);
                    surf.flush ();

                    var png_buf = new GLib.ByteArray ();
                    surf.write_to_png_stream ((data) => {
                        png_buf.append (data);
                        return Cairo.Status.SUCCESS;
                    });
                    var asset = pres.assets.add_bytes (new GLib.Bytes (png_buf.data), "png", "image/png");
                    if (asset != null) {
                        var slide = new SlideModel ();
                        var img = new CanvasItemModel (CanvasItemType.IMAGE);
                        img.x = -583.0; img.y = 0.0; img.width = 2666.0; img.height = 1500.0;
                        img.asset_id = asset.id;
                        slide.items.add (img);
                        pres.slides.add (slide);
                    }
                }
            } else if (zip.map.has_key ("preview.jpg") || zip.map.has_key ("QuickLook/Thumbnail.jpg")) {
                var jbytes = zip.map["preview.jpg"] ?? zip.map["QuickLook/Thumbnail.jpg"];
                var asset = pres.assets.add_bytes (jbytes, "jpg", "image/jpeg");
                if (asset != null) {
                    var slide = new SlideModel ();
                    var img = new CanvasItemModel (CanvasItemType.IMAGE);
                    img.x = -583.0; img.y = 0.0; img.width = 2666.0; img.height = 1500.0;
                    img.asset_id = asset.id;
                    slide.items.add (img);
                    pres.slides.add (slide);
                }
            }

            if (pres.slides.size == 0) {
                pres.slides.add (new SlideModel ());
            }
            return pres;
        }

        public static void export_keynote (Presentation pres, GLib.File dest) throws GLib.Error {
            var entries = new Gee.HashMap<string, GLib.Bytes> ();
            var order = new Gee.ArrayList<string> ();

            // Render QuickLook/Preview.pdf using Cairo.PdfSurface so Keynote & Belfalas read every slide
            string tmp_pdf = Path.build_filename (Environment.get_tmp_dir (), "belfalas-key-%s.pdf".printf (GLib.Uuid.string_random ()));
            int w = 1280;
            int h = (int) Math.round (1280.0 / pres.aspect_ratio.to_double ());
            var pdf = new Cairo.PdfSurface (tmp_pdf, w, h);
            var cr = new Cairo.Context (pdf);
            if (pres.engine == EngineKind.CANVAS) {
                for (int i = 0; i < pres.slides.size; i++) {
                    CanvasRenderer.render_slide (cr, pres.slides[i], pres.assets, w, h, int.MAX, pres.aspect_ratio);
                    pdf.show_page ();
                }
            } else {
                cr.set_source_rgb (1.0, 1.0, 1.0);
                cr.paint ();
                pdf.show_page ();
            }
            pdf.finish ();

            uint8[] pdf_raw;
            File.new_for_path (tmp_pdf).load_contents (null, out pdf_raw, null);
            FileUtils.unlink (tmp_pdf);

            order.add ("QuickLook/Preview.pdf");
            entries["QuickLook/Preview.pdf"] = new GLib.Bytes (pdf_raw);

            string apxl = "<?xml version=\"1.0\"?><key:presentation xmlns:key=\"http://developer.apple.com/namespaces/keynote2\"><key:title>%s</key:title></key:presentation>".printf (
                GLib.Markup.escape_text (pres.title)
            );
            order.add ("index.apxl");
            entries["index.apxl"] = new GLib.Bytes (apxl.data);

            write_zip_entries (dest, order, entries);
        }

        // ==================== LEGACY .PPT (NATIVE OLE2 + OPTIONAL LIBREOFFICE) ====================

        private static void run_soffice_with_timeout (
            string soffice,
            string workdir,
            string convert_to,
            string input_path,
            int timeout_seconds = 30
        ) throws GLib.Error {
            string profile_dir = Path.build_filename (workdir, "lo-profile");
            DirUtils.create_with_parents (profile_dir, 0700);
            string profile_uri = GLib.Filename.to_uri (profile_dir);
            string[] argv = {
                soffice,
                "--headless",
                "-env:UserInstallation=" + profile_uri,
                "--convert-to",
                convert_to,
                "--outdir",
                workdir,
                input_path
            };
            var proc = new GLib.Subprocess.newv (argv, GLib.SubprocessFlags.NONE);
            var cancellable = new GLib.Cancellable ();
            var done_mutex = GLib.Mutex ();
            var done_cond = GLib.Cond ();
            bool finished = false;

            var watchdog = new GLib.Thread<void*> ("belfalas-soffice-watchdog", () => {
                int64 end_time = GLib.get_monotonic_time () + ((int64) timeout_seconds) * 1000000;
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

            try {
                proc.wait_check (cancellable);
            } catch (GLib.Error e) {
                if (cancellable.is_cancelled ()) {
                    proc.force_exit ();
                }
                throw e;
            } finally {
                done_mutex.lock ();
                finished = true;
                done_cond.signal ();
                done_mutex.unlock ();
                watchdog.join ();
            }
        }

        public static Presentation import_ppt (GLib.File file) throws GLib.Error {
            string? soffice = Environment.find_program_in_path ("soffice");
            if (soffice == null || FileUtils.test ("/.flatpak-info", FileTest.EXISTS)) {
                return import_ppt_ole2 (file);
            }
            string workdir = DirUtils.mkdtemp (Path.build_filename (Environment.get_tmp_dir (), "belfalas-ppt-XXXXXX"));
            try {
                string input_path = Path.build_filename (workdir, "input.ppt");
                var input_file = GLib.File.new_for_path (input_path);
                file.copy (input_file, GLib.FileCopyFlags.OVERWRITE, null, null);
                run_soffice_with_timeout (soffice, workdir, "pptx", input_path, 30);
                var converted = GLib.File.new_for_path (Path.build_filename (workdir, "input.pptx"));
                return import_pptx (converted);
            } catch (GLib.Error e) {
                return import_ppt_ole2 (file);
            } finally {
                clean_dir (workdir);
            }
        }

        public static void export_ppt (Presentation pres, GLib.File dest) throws GLib.Error {
            string? soffice = Environment.find_program_in_path ("soffice");
            if (soffice == null || FileUtils.test ("/.flatpak-info", FileTest.EXISTS)) {
                export_ppt_ole2 (pres, dest);
                return;
            }
            string workdir = DirUtils.mkdtemp (Path.build_filename (Environment.get_tmp_dir (), "belfalas-ppt-out-XXXXXX"));
            try {
                string tmp_pptx_path = Path.build_filename (workdir, "deck.pptx");
                var tmp_pptx = GLib.File.new_for_path (tmp_pptx_path);
                export_pptx (pres, tmp_pptx);
                run_soffice_with_timeout (soffice, workdir, "ppt", tmp_pptx_path, 30);
                var out_ppt = GLib.File.new_for_path (Path.build_filename (workdir, "deck.ppt"));
                out_ppt.copy (dest, GLib.FileCopyFlags.OVERWRITE, null, null);
            } catch (GLib.Error e) {
                export_ppt_ole2 (pres, dest);
            } finally {
                clean_dir (workdir);
            }
        }

        private static Gee.ArrayList<Gee.ArrayList<string>> extract_slides_text (Presentation pres) {
            var slides = new Gee.ArrayList<Gee.ArrayList<string>> ();
            if (pres.engine == EngineKind.CANVAS) {
                foreach (var slide in pres.slides) {
                    var list = new Gee.ArrayList<string> ();
                    foreach (var item in slide.items) {
                        if (item.item_type == CanvasItemType.TEXT && item.text.strip ().length > 0) {
                            list.add (item.text);
                        }
                    }
                    slides.add (list);
                }
            } else if (pres.engine == EngineKind.WEB_MARKDOWN && pres.web_deck != null) {
                string md = pres.web_deck.markdown_source ?? "";
                var parts = MarkdownRenderer.split_slides (md);
                // Also split single-chunk Markdown on H1/H2 headings if no --- separators were used
                if (parts.size == 1 && !md.contains ("\n---\n")) {
                    var heading_parts = new Gee.ArrayList<string> ();
                    var cur = new StringBuilder ();
                    bool in_f = false;
                    foreach (string raw_line in parts[0].split ("\n")) {
                        string tr = raw_line.strip ();
                        if (tr.has_prefix ("```") || tr.has_prefix ("~~~")) in_f = !in_f;
                        if (!in_f && (tr.has_prefix ("# ") || tr.has_prefix ("## ")) && cur.str.strip ().length > 0) {
                            heading_parts.add (cur.str.strip ());
                            cur.truncate (0);
                        }
                        cur.append (raw_line).append_c ('\n');
                    }
                    if (cur.str.strip ().length > 0) heading_parts.add (cur.str.strip ());
                    if (heading_parts.size > 1) parts = heading_parts;
                }
                foreach (string part in parts) {
                    var list = new Gee.ArrayList<string> ();
                    var body = new StringBuilder ();
                    foreach (string raw_line in part.split ("\n")) {
                        string t = raw_line.strip ();
                        if (t.length == 0 || t == "---") continue;
                        if (t.has_prefix ("#")) {
                            while (t.has_prefix ("#")) t = t.substring (1);
                            t = t.strip ();
                            if (list.size == 0 && t.length > 0) {
                                list.add (t);
                                continue;
                            }
                        }
                        if (body.len > 0) body.append_c ('\n');
                        body.append (t);
                    }
                    if (body.len > 0) list.add (body.str);
                    if (list.size > 0) slides.add (list);
                }
            } else if (pres.engine == EngineKind.LATEX_BEAMER && pres.beamer_deck != null) {
                string tex = pres.beamer_deck.tex_source ?? "";
                int pos = 0;
                while (true) {
                    int start = tex.index_of ("\\begin{frame}", pos);
                    if (start < 0) break;
                    int end = tex.index_of ("\\end{frame}", start);
                    if (end < 0) break;
                    string chunk = tex.substring (start + "\\begin{frame}".length, end - (start + "\\begin{frame}".length));
                    var list = new Gee.ArrayList<string> ();
                    var body = new StringBuilder ();
                    foreach (string raw_line in chunk.split ("\n")) {
                        string t = raw_line.strip ();
                        if (t.length == 0 || t.has_prefix ("%")) continue;
                        if (t.has_prefix ("\\frametitle{") && t.has_suffix ("}")) {
                            list.add (t.substring (12, t.length - 13));
                            continue;
                        }
                        if (t.has_prefix ("{") && t.has_suffix ("}") && list.size == 0) {
                            list.add (t.substring (1, t.length - 2));
                            continue;
                        }
                        if (t.has_prefix ("\\begin{") || t.has_prefix ("\\end{") || t == "\\pause" || t == "\\titlepage" || t == "\\maketitle") {
                            continue;
                        }
                        if (t.has_prefix ("\\item ")) {
                            t = "• " + t.substring (6).strip ();
                        }
                        if (body.len > 0) body.append_c ('\n');
                        body.append (t);
                    }
                    if (body.len > 0) list.add (body.str);
                    if (list.size > 0) slides.add (list);
                    pos = end + "\\end{frame}".length;
                }
            }
            if (slides.size == 0) {
                var fallback = new Gee.ArrayList<string> ();
                fallback.add (pres.title.length > 0 ? pres.title : "Presentation");
                slides.add (fallback);
            }
            return slides;
        }

        private static void buf_append_u16 (GLib.ByteArray buf, uint16 v) {
            uint8[] b = { (uint8) (v & 0xFF), (uint8) ((v >> 8) & 0xFF) };
            buf.append (b);
        }

        private static void buf_append_u32 (GLib.ByteArray buf, uint32 v) {
            uint8[] b = {
                (uint8) (v & 0xFF),
                (uint8) ((v >> 8) & 0xFF),
                (uint8) ((v >> 16) & 0xFF),
                (uint8) ((v >> 24) & 0xFF)
            };
            buf.append (b);
        }

        private static void buf_append_zeros (GLib.ByteArray buf, int count) {
            if (count <= 0) return;
            uint8[] z = new uint8[count];
            buf.append (z);
        }

        private static void buf_write_u32_at (uint8[] data, int offset, uint32 v) {
            data[offset] = (uint8) (v & 0xFF);
            data[offset + 1] = (uint8) ((v >> 8) & 0xFF);
            data[offset + 2] = (uint8) ((v >> 16) & 0xFF);
            data[offset + 3] = (uint8) ((v >> 24) & 0xFF);
        }

        private static uint16 read_u16_le (uint8[] data, int off) {
            return (uint16) data[off] | ((uint16) data[off + 1] << 8);
        }

        private static uint32 read_u32_le (uint8[] data, int off) {
            return (uint32) data[off]
                | ((uint32) data[off + 1] << 8)
                | ((uint32) data[off + 2] << 16)
                | ((uint32) data[off + 3] << 24);
        }

        private static uint8[] utf8_to_utf16le (string s) {
            var buf = new GLib.ByteArray ();
            int idx = 0;
            unichar ch;
            while (s.get_next_char (ref idx, out ch)) {
                if (ch <= 0xFFFF) {
                    buf_append_u16 (buf, (uint16) ch);
                } else {
                    uint32 u = (uint32) ch - 0x10000;
                    buf_append_u16 (buf, (uint16) (0xD800 + (u >> 10)));
                    buf_append_u16 (buf, (uint16) (0xDC00 + (u & 0x3FF)));
                }
            }
            return buf.data;
        }

        private static string utf16le_to_utf8 (uint8[] data, int off, int len) {
            var sb = new StringBuilder ();
            int end = int.min (data.length, off + len);
            int i = off;
            while (i + 1 < end) {
                uint16 w1 = read_u16_le (data, i);
                i += 2;
                if (w1 >= 0xD800 && w1 <= 0xDBFF && i + 1 < end) {
                    uint16 w2 = read_u16_le (data, i);
                    if (w2 >= 0xDC00 && w2 <= 0xDFFF) {
                        i += 2;
                        unichar cp = (unichar) (0x10000 + (((uint32) (w1 - 0xD800) << 10) | (uint32) (w2 - 0xDC00)));
                        sb.append_unichar (cp);
                        continue;
                    }
                }
                if (w1 == 0x000D) {
                    sb.append_c ('\n');
                } else if (w1 != 0) {
                    sb.append_unichar ((unichar) w1);
                }
            }
            return sb.str;
        }

        private static void ppt_append_record (GLib.ByteArray buf, uint16 ver_inst, uint16 rec_type, uint8[] payload) {
            buf_append_u16 (buf, ver_inst);
            buf_append_u16 (buf, rec_type);
            buf_append_u32 (buf, (uint32) payload.length);
            if (payload.length > 0) {
                buf.append (payload);
            }
        }

        private static uint8[] build_summary_info_stream (string title, string author) {
            var ps = new GLib.ByteArray ();
            // PropertySetStream header (28 bytes)
            buf_append_u16 (ps, 0xFFFE); // ByteOrder
            buf_append_u16 (ps, 0x0000); // Version
            buf_append_u32 (ps, 0x00020006); // SystemIdentifier
            buf_append_zeros (ps, 16); // CLSID
            buf_append_u32 (ps, 1); // NumPropertySets
            // FMTID_SummaryInformation: F29F85E0-4FF9-1068-AB91-08002B27B3D9
            uint8[] fmtid = {
                0xE0, 0x85, 0x9F, 0xF2, 0xF9, 0x4F, 0x68, 0x10,
                0xAB, 0x91, 0x08, 0x00, 0x2B, 0x27, 0xB3, 0xD9
            };
            ps.append (fmtid);
            buf_append_u32 (ps, 48); // Offset to PropertySet

            // PropertySet at offset 48
            var sec = new GLib.ByteArray ();
            buf_append_u32 (sec, 0); // Size placeholder
            buf_append_u32 (sec, 3); // NumProperties (CodePage + Title + Author)
            buf_append_u32 (sec, 1); // PIDSI_CODEPAGE
            int off_cp_pos = (int) sec.len;
            buf_append_u32 (sec, 0);
            buf_append_u32 (sec, 2); // PIDSI_TITLE
            int off_title_pos = (int) sec.len;
            buf_append_u32 (sec, 0);
            buf_append_u32 (sec, 4); // PIDSI_AUTHOR
            int off_author_pos = (int) sec.len;
            buf_append_u32 (sec, 0);

            buf_write_u32_at (sec.data, off_cp_pos, sec.len);
            buf_append_u32 (sec, 2); // VT_I2
            buf_append_u32 (sec, 65001); // UTF-8 codepage

            string t_str = (title.length > 0 ? title : "Belfalas Presentation").make_valid ();
            string a_str = (author.length > 0 ? author : "Belfalas").make_valid ();

            buf_write_u32_at (sec.data, off_title_pos, sec.len);
            buf_append_u32 (sec, 30); // VT_LPSTR
            uint8[] t_bytes = t_str.data;
            buf_append_u32 (sec, (uint32) t_bytes.length + 1);
            sec.append (t_bytes);
            buf_append_zeros (sec, 1);
            while (sec.len % 4 != 0) buf_append_zeros (sec, 1);

            buf_write_u32_at (sec.data, off_author_pos, sec.len);
            buf_append_u32 (sec, 30); // VT_LPSTR
            uint8[] a_bytes = a_str.data;
            buf_append_u32 (sec, (uint32) a_bytes.length + 1);
            sec.append (a_bytes);
            buf_append_zeros (sec, 1);
            while (sec.len % 4 != 0) buf_append_zeros (sec, 1);

            buf_write_u32_at (sec.data, 0, sec.len);
            ps.append (sec.data);
            return ps.data;
        }

        private static uint8[] build_ole2_compound (
            uint8[] current_user_data,
            uint8[] ppt_doc_data,
            uint8[] summary_data
        ) {
            const uint32 SECTOR_SIZE = 512;
            const uint32 MINI_SECTOR_SIZE = 64;
            const uint32 MINI_CUTOFF = 4096;
            const uint32 ENDOFCHAIN = 0xFFFFFFFEU;
            const uint32 FREESECT = 0xFFFFFFFFU;
            const uint32 FATSECT = 0xFFFFFFFDU;
            const uint32 NOSTREAM = 0xFFFFFFFFU;

            var fat = new Gee.ArrayList<uint32> ();
            var minifat = new Gee.ArrayList<uint32> ();
            var mini_stream = new GLib.ByteArray ();
            var reg_sectors = new GLib.ByteArray ();
            uint32 reg_sector_count = 0;

            uint32 cu_start = ENDOFCHAIN;
            uint32 ppt_start = ENDOFCHAIN;
            uint32 sum_start = ENDOFCHAIN;

            var streams = new Gee.ArrayList<GLib.Bytes> ();
            streams.add (new GLib.Bytes (current_user_data));
            streams.add (new GLib.Bytes (ppt_doc_data));
            streams.add (new GLib.Bytes (summary_data));
            uint32[] starts = { ENDOFCHAIN, ENDOFCHAIN, ENDOFCHAIN };

            for (int s = 0; s < 3; s++) {
                unowned uint8[] sdata = streams[s].get_data ();
                if (sdata.length == 0) continue;
                if (sdata.length < (int) MINI_CUTOFF) {
                    uint32 n_mini = (uint32) ((sdata.length + MINI_SECTOR_SIZE - 1) / MINI_SECTOR_SIZE);
                    uint32 first_m = (uint32) minifat.size;
                    starts[s] = first_m;
                    for (uint32 m = 0; m < n_mini; m++) {
                        uint32 off = m * MINI_SECTOR_SIZE;
                        uint32 copy_len = (uint32) int.min ((int) MINI_SECTOR_SIZE, sdata.length - (int) off);
                        uint8[] slice = new uint8[MINI_SECTOR_SIZE];
                        Memory.copy (slice, &sdata[off], copy_len);
                        mini_stream.append (slice);
                        minifat.add (m + 1 < n_mini ? first_m + m + 1 : ENDOFCHAIN);
                    }
                } else {
                    uint32 n_sec = (uint32) ((sdata.length + SECTOR_SIZE - 1) / SECTOR_SIZE);
                    uint32 first_s = reg_sector_count;
                    starts[s] = first_s;
                    for (uint32 k = 0; k < n_sec; k++) {
                        uint32 off = k * SECTOR_SIZE;
                        uint32 copy_len = (uint32) int.min ((int) SECTOR_SIZE, sdata.length - (int) off);
                        uint8[] sec = new uint8[SECTOR_SIZE];
                        Memory.copy (sec, &sdata[off], copy_len);
                        reg_sectors.append (sec);
                        reg_sector_count++;
                        fat.add (k + 1 < n_sec ? first_s + k + 1 : ENDOFCHAIN);
                    }
                }
            }

            cu_start = starts[0];
            ppt_start = starts[1];
            sum_start = starts[2];

            // Store mini_stream in regular sectors (Root Entry stream)
            uint32 root_start = ENDOFCHAIN;
            uint32 root_size = mini_stream.len;
            if (root_size > 0) {
                uint32 n_sec = (root_size + SECTOR_SIZE - 1) / SECTOR_SIZE;
                root_start = reg_sector_count;
                for (uint32 k = 0; k < n_sec; k++) {
                    uint32 off = k * SECTOR_SIZE;
                    uint32 copy_len = (uint32) int.min ((int) SECTOR_SIZE, (int) (root_size - off));
                    uint8[] sec = new uint8[SECTOR_SIZE];
                    Memory.copy (sec, &mini_stream.data[off], copy_len);
                    reg_sectors.append (sec);
                    reg_sector_count++;
                    fat.add (k + 1 < n_sec ? root_start + k + 1 : ENDOFCHAIN);
                }
            }

            // Store MiniFAT in regular sectors
            uint32 minifat_start = ENDOFCHAIN;
            uint32 minifat_sec_count = 0;
            if (minifat.size > 0) {
                var mf_bytes = new GLib.ByteArray ();
                foreach (uint32 val in minifat) buf_append_u32 (mf_bytes, val);
                while (mf_bytes.len % SECTOR_SIZE != 0) buf_append_u32 (mf_bytes, FREESECT);
                minifat_sec_count = mf_bytes.len / SECTOR_SIZE;
                minifat_start = reg_sector_count;
                for (uint32 k = 0; k < minifat_sec_count; k++) {
                    uint8[] sec = new uint8[SECTOR_SIZE];
                    Memory.copy (sec, &mf_bytes.data[k * SECTOR_SIZE], SECTOR_SIZE);
                    reg_sectors.append (sec);
                    reg_sector_count++;
                    fat.add (k + 1 < minifat_sec_count ? minifat_start + k + 1 : ENDOFCHAIN);
                }
            }

            // Build Directory sector (4 entries * 128 bytes = 512 bytes)
            uint32 dir_start = reg_sector_count;
            var dir_buf = new GLib.ByteArray ();
            string[] dir_names = { "Root Entry", "Current User", "PowerPoint Document", "\x05SummaryInformation" };
            uint8[] dir_types = { 5, 2, 2, 2 };
            uint32[] dir_left = { NOSTREAM, NOSTREAM, 1, NOSTREAM };
            uint32[] dir_right = { NOSTREAM, NOSTREAM, 3, NOSTREAM };
            uint32[] dir_child = { 2, NOSTREAM, NOSTREAM, NOSTREAM };
            uint32[] dir_starts = { root_start, cu_start, ppt_start, sum_start };
            uint32[] dir_sizes = { root_size, (uint32) current_user_data.length, (uint32) ppt_doc_data.length, (uint32) summary_data.length };

            for (int e = 0; e < 4; e++) {
                uint8[] name_u16 = utf8_to_utf16le (dir_names[e]);
                int name_byte_len = name_u16.length + 2; // + null terminator
                dir_buf.append (name_u16);
                buf_append_zeros (dir_buf, 64 - name_u16.length);
                buf_append_u16 (dir_buf, (uint16) name_byte_len);
                uint8[] meta = { dir_types[e], 1 }; // object type, black color
                dir_buf.append (meta);
                buf_append_u32 (dir_buf, dir_left[e]);
                buf_append_u32 (dir_buf, dir_right[e]);
                buf_append_u32 (dir_buf, dir_child[e]);
                buf_append_zeros (dir_buf, 16 + 4 + 8 + 8); // CLSID, state, create/mod times
                buf_append_u32 (dir_buf, dir_starts[e]);
                buf_append_u32 (dir_buf, dir_sizes[e]);
                buf_append_u32 (dir_buf, 0); // high size
            }
            reg_sectors.append (dir_buf.data);
            reg_sector_count++;
            fat.add (ENDOFCHAIN);

            // Compute number of FAT sectors needed (128 entries per sector)
            uint32 n_fat_sectors = 1;
            while ((uint32) fat.size + n_fat_sectors > n_fat_sectors * 128) {
                n_fat_sectors++;
            }
            var fat_sector_ids = new Gee.ArrayList<uint32> ();
            for (uint32 f = 0; f < n_fat_sectors; f++) {
                fat_sector_ids.add (reg_sector_count + f);
                fat.add (FATSECT);
            }
            while (fat.size < (int) (n_fat_sectors * 128)) {
                fat.add (FREESECT);
            }
            for (uint32 f = 0; f < n_fat_sectors; f++) {
                var fsec = new GLib.ByteArray ();
                for (int j = 0; j < 128; j++) {
                    buf_append_u32 (fsec, fat[(int) (f * 128 + j)]);
                }
                reg_sectors.append (fsec.data);
                reg_sector_count++;
            }

            // Build 512-byte OLE2 Header
            var out_buf = new GLib.ByteArray ();
            uint8[] sig = { 0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1 };
            out_buf.append (sig);
            buf_append_zeros (out_buf, 16); // CLSID
            buf_append_u16 (out_buf, 0x003E); // MinorVersion
            buf_append_u16 (out_buf, 0x0003); // MajorVersion (v3 = 512B sectors)
            buf_append_u16 (out_buf, 0xFFFE); // ByteOrder
            buf_append_u16 (out_buf, 9); // SectorShift (512)
            buf_append_u16 (out_buf, 6); // MiniSectorShift (64)
            buf_append_zeros (out_buf, 6); // Reserved
            buf_append_u32 (out_buf, 0); // NumDirSectors (0 for v3)
            buf_append_u32 (out_buf, n_fat_sectors);
            buf_append_u32 (out_buf, dir_start);
            buf_append_u32 (out_buf, 0); // TransactionSignature
            buf_append_u32 (out_buf, MINI_CUTOFF);
            buf_append_u32 (out_buf, minifat_start);
            buf_append_u32 (out_buf, minifat_sec_count);
            buf_append_u32 (out_buf, ENDOFCHAIN); // FirstDifatSector
            buf_append_u32 (out_buf, 0); // NumDifatSectors
            for (int i = 0; i < 109; i++) {
                buf_append_u32 (out_buf, i < fat_sector_ids.size ? fat_sector_ids[i] : FREESECT);
            }

            out_buf.append (reg_sectors.data);
            return out_buf.data;
        }

        public static void export_ppt_ole2 (Presentation pres, GLib.File dest) throws GLib.Error {
            var slides = extract_slides_text (pres);

            // Build SlideListWithText (4080)
            var slwt_inner = new GLib.ByteArray ();
            for (int i = 0; i < slides.size; i++) {
                var texts = slides[i];
                var spa = new GLib.ByteArray ();
                buf_append_u32 (spa, (uint32) (i + 2)); // psrRef
                buf_append_u32 (spa, 4); // flags
                buf_append_u32 (spa, (uint32) texts.size); // numberTexts
                buf_append_u32 (spa, (uint32) (256 + i)); // slideId
                buf_append_u32 (spa, 0); // reserved
                ppt_append_record (slwt_inner, 0x0000, 1011, spa.data);

                for (int t = 0; t < texts.size; t++) {
                    var tha = new GLib.ByteArray ();
                    buf_append_u32 (tha, (uint32) ((t == 0) ? 0 : 1));
                    ppt_append_record (slwt_inner, 0x0000, 3999, tha.data);

                    uint8[] utf16 = utf8_to_utf16le (texts[t].replace ("\n", "\r"));
                    ppt_append_record (slwt_inner, 0x0000, 4000, utf16);
                }
            }

            // DocumentAtom (1001, 40 bytes)
            var doc_atom = new GLib.ByteArray ();
            buf_append_u32 (doc_atom, 5760); // slideSize.x
            buf_append_u32 (doc_atom, pres.aspect_ratio == AspectRatio.RATIO_4_3 ? 4320 : 3240); // slideSize.y
            buf_append_u32 (doc_atom, 4320); // notesSize.x
            buf_append_u32 (doc_atom, 5760); // notesSize.y
            buf_append_u32 (doc_atom, 1); // serverZoom num
            buf_append_u32 (doc_atom, 1); // serverZoom den
            buf_append_u32 (doc_atom, 0); // notesMasterPersistIdRef
            buf_append_u32 (doc_atom, 0); // handoutMasterPersistIdRef
            buf_append_u16 (doc_atom, 1); // firstSlideNumber
            buf_append_u16 (doc_atom, 0); // slideSizeType
            buf_append_zeros (doc_atom, 4); // flags

            var doc_inner = new GLib.ByteArray ();
            ppt_append_record (doc_inner, 0x0001, 1001, doc_atom.data);
            ppt_append_record (doc_inner, 0x000F, 4080, slwt_inner.data);

            var ppt_doc = new GLib.ByteArray ();
            ppt_append_record (ppt_doc, 0x000F, 1000, doc_inner.data);

            // PersistPtrIncrementalBlock (6002)
            uint32 persist_offset = ppt_doc.len;
            var persist_payload = new GLib.ByteArray ();
            buf_append_u32 (persist_payload, (1U << 20) | 1U); // count=1, startId=1
            buf_append_u32 (persist_payload, 0); // DocumentContainer at offset 0
            ppt_append_record (ppt_doc, 0x0000, 6002, persist_payload.data);

            // UserEditAtom (4085)
            uint32 user_edit_offset = ppt_doc.len;
            var ue = new GLib.ByteArray ();
            buf_append_u32 (ue, 256); // lastSlideIdRef
            buf_append_u16 (ue, 0x0300); // version
            uint8[] maj_min = { 0, 3 };
            ue.append (maj_min);
            buf_append_u32 (ue, 0); // offsetLastEdit
            buf_append_u32 (ue, persist_offset); // offsetPersistDirectory
            buf_append_u32 (ue, 1); // docPersistIdRef
            buf_append_u32 (ue, (uint32) (2 + slides.size)); // persistIdSeed
            buf_append_u16 (ue, 1); // lastView
            buf_append_u16 (ue, 0); // unused
            ppt_append_record (ppt_doc, 0x0000, 4085, ue.data);

            // Current User stream (CurrentUserAtom 4086)
            var cu_payload = new GLib.ByteArray ();
            buf_append_u32 (cu_payload, 20); // size
            buf_append_u32 (cu_payload, 0xE391C05FU); // headerToken
            buf_append_u32 (cu_payload, user_edit_offset);
            buf_append_u16 (cu_payload, 8); // lenUserName
            buf_append_u16 (cu_payload, 0x03F4); // docFileVersion
            uint8[] cu_ver = { 3, 0, 0, 0 };
            cu_payload.append (cu_ver);
            cu_payload.append ("Belfalas".data);
            buf_append_u32 (cu_payload, 8); // relVersion
            cu_payload.append (utf8_to_utf16le ("Belfalas"));

            var cu_stream = new GLib.ByteArray ();
            ppt_append_record (cu_stream, 0x0000, 4086, cu_payload.data);

            uint8[] summary_stream = build_summary_info_stream (pres.title, pres.author);
            uint8[] ole2_bytes = build_ole2_compound (cu_stream.data, ppt_doc.data, summary_stream);

            var stream = dest.replace (null, false, GLib.FileCreateFlags.REPLACE_DESTINATION);
            size_t written;
            stream.write_all (ole2_bytes, out written);
            stream.close ();
        }

        private static uint8[] read_ole2_chain (uint8[] file_bytes, uint32[] fat, uint32 start_sec, uint32 sec_size, int max_bytes = -1) {
            var out_buf = new GLib.ByteArray ();
            uint32 cur = start_sec;
            int guard = 0;
            uint64 total_len = (uint64) file_bytes.length;
            while (cur < (uint32) fat.length && cur != 0xFFFFFFFE && cur != 0xFFFFFFFF && guard < 100000) {
                uint64 off = ((uint64) cur + 1) * (uint64) sec_size;
                if (off + (uint64) sec_size <= total_len) {
                    uint8[] slice = new uint8[sec_size];
                    Memory.copy (slice, &file_bytes[(int) off], sec_size);
                    out_buf.append (slice);
                }
                cur = fat[cur];
                guard++;
                if (max_bytes > 0 && (int) out_buf.len >= max_bytes) break;
            }
            if (max_bytes > 0 && (int) out_buf.len > max_bytes) {
                uint8[] trimmed = new uint8[max_bytes];
                Memory.copy (trimmed, out_buf.data, max_bytes);
                return trimmed;
            }
            return out_buf.data;
        }

        private static uint8[] read_ole2_minichain (uint8[] mini_stream, uint32[] minifat, uint32 start_mini, uint32 mini_size, int stream_len) {
            var out_buf = new GLib.ByteArray ();
            uint32 cur = start_mini;
            int guard = 0;
            uint64 total_len = (uint64) mini_stream.length;
            while (cur < (uint32) minifat.length && cur != 0xFFFFFFFE && cur != 0xFFFFFFFF && guard < 100000) {
                uint64 off = (uint64) cur * (uint64) mini_size;
                if (off + (uint64) mini_size <= total_len) {
                    uint8[] slice = new uint8[mini_size];
                    Memory.copy (slice, &mini_stream[(int) off], mini_size);
                    out_buf.append (slice);
                }
                cur = minifat[cur];
                guard++;
                if ((int) out_buf.len >= stream_len) break;
            }
            if ((int) out_buf.len > stream_len) {
                uint8[] trimmed = new uint8[stream_len];
                Memory.copy (trimmed, out_buf.data, stream_len);
                return trimmed;
            }
            return out_buf.data;
        }

        private static void parse_ppt_records (uint8[] data, int start, int end, Presentation pres, ref SlideModel? cur_slide, bool in_notes = false) {
            int pos = start;
            while (pos + 8 <= end) {
                uint16 ver_inst = read_u16_le (data, pos);
                uint16 rec_type = read_u16_le (data, pos + 2);
                uint32 rec_len = read_u32_le (data, pos + 4);
                pos += 8;
                if ((uint64) pos + (uint64) rec_len > (uint64) end) break;

                uint16 rec_ver = ver_inst & 0x0F;
                uint16 rec_inst = ver_inst >> 4;
                if (rec_ver == 0x0F) {
                    bool child_notes = in_notes || (rec_type == 1008) || (rec_type == 4080 && rec_inst == 2);
                    parse_ppt_records (data, pos, pos + (int) rec_len, pres, ref cur_slide, child_notes);
                } else if (rec_type == 1011) {
                    if (!in_notes) {
                        cur_slide = new SlideModel ();
                        pres.slides.add (cur_slide);
                    }
                } else if (rec_type == 4000 || rec_type == 4008) {
                    string text;
                    if (rec_type == 4000) {
                        text = utf16le_to_utf8 (data, pos, (int) rec_len);
                    } else {
                        var sb = new StringBuilder ();
                        for (int k = 0; k < (int) rec_len; k++) {
                            uint8 b = data[pos + k];
                            if (b == 0x0D) sb.append_c ('\n');
                            else if (b >= 0x20) sb.append_unichar ((unichar) b);
                        }
                        text = sb.str;
                    }
                    if (text.strip ().length > 0) {
                        if (in_notes) {
                            if (cur_slide != null) {
                                if (cur_slide.notes.length > 0) cur_slide.notes += "\n";
                                cur_slide.notes += text.strip ();
                            }
                        } else {
                            if (cur_slide == null) {
                                cur_slide = new SlideModel ();
                                pres.slides.add (cur_slide);
                            }
                            var item = new CanvasItemModel (CanvasItemType.TEXT);
                            int idx = cur_slide.items.size;
                            item.x = 80.0;
                            item.y = 80.0 + idx * 110.0;
                            item.width = 1760.0;
                            item.height = 90.0;
                            item.font_size = (idx == 0) ? 44 : 28;
                            item.text = text;
                            cur_slide.items.add (item);
                        }
                    }
                }
                pos += (int) rec_len;
            }
        }

        public static Presentation import_ppt_ole2 (GLib.File file) throws GLib.Error {
            string? path = file.get_path ();
            uint8[] bytes;
            if (path != null) {
                FileUtils.get_data (path, out bytes);
            } else {
                var stream = file.read ();
                var ba = new GLib.ByteArray ();
                uint8[] chunk = new uint8[8192];
                ssize_t n;
                while ((n = stream.read (chunk)) > 0) {
                    ba.append (chunk[0:n]);
                }
                bytes = ba.data;
            }

            if (bytes.length < 512) {
                throw new OfficeInteropError.INVALID_ARCHIVE ("File too small to be a valid .ppt OLE2 document");
            }
            uint8[] magic = { 0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1 };
            for (int i = 0; i < 8; i++) {
                if (bytes[i] != magic[i]) {
                    throw new OfficeInteropError.INVALID_ARCHIVE ("Invalid OLE2 signature in .ppt file");
                }
            }

            uint16 sec_shift = read_u16_le (bytes, 30);
            uint16 mini_shift = read_u16_le (bytes, 32);
            if (sec_shift < 9 || sec_shift > 12 || mini_shift < 3 || mini_shift > sec_shift) {
                throw new OfficeInteropError.INVALID_ARCHIVE ("Invalid OLE2 sector shift in .ppt header");
            }
            uint32 sec_size = 1U << sec_shift;
            uint32 mini_size = 1U << mini_shift;
            uint32 num_fat = read_u32_le (bytes, 44);
            uint32 dir_start = read_u32_le (bytes, 48);
            uint32 mini_cutoff = read_u32_le (bytes, 56);
            uint32 minifat_start = read_u32_le (bytes, 60);

            uint32 first_difat = read_u32_le (bytes, 68);
            uint32 num_difat = read_u32_le (bytes, 72);

            var fat_sector_indices = new Gee.ArrayList<uint32> ();
            int header_difat = (int) uint32.min (num_fat, 109);
            for (int i = 0; i < header_difat; i++) {
                uint32 fsec = read_u32_le (bytes, 76 + i * 4);
                if (fsec == 0xFFFFFFFFU) break;
                fat_sector_indices.add (fsec);
            }

            uint64 total_file_len = (uint64) bytes.length;
            uint32 cur_difat = first_difat;
            uint32 difat_guard = 0;
            uint32 entries_per_difat = (sec_size / 4) - 1;
            while (fat_sector_indices.size < (int) num_fat &&
                   cur_difat != 0xFFFFFFFEU && cur_difat != 0xFFFFFFFFU &&
                   difat_guard < num_difat + 16) {
                uint64 doff = ((uint64) cur_difat + 1) * (uint64) sec_size;
                if (doff + (uint64) sec_size > total_file_len) break;
                for (uint32 j = 0; j < entries_per_difat && fat_sector_indices.size < (int) num_fat; j++) {
                    uint32 fsec = read_u32_le (bytes, (int) (doff + (uint64) j * 4));
                    if (fsec == 0xFFFFFFFFU) break;
                    fat_sector_indices.add (fsec);
                }
                cur_difat = read_u32_le (bytes, (int) (doff + (uint64) entries_per_difat * 4));
                difat_guard++;
            }

            var fat_list = new Gee.ArrayList<uint32> ();
            foreach (uint32 fsec in fat_sector_indices) {
                uint64 off = ((uint64) fsec + 1) * (uint64) sec_size;
                if (off + (uint64) sec_size > total_file_len) continue;
                for (uint32 j = 0; j < sec_size / 4; j++) {
                    fat_list.add (read_u32_le (bytes, (int) (off + (uint64) j * 4)));
                }
            }
            uint32[] fat = fat_list.to_array ();

            uint8[] dir_bytes = read_ole2_chain (bytes, fat, dir_start, sec_size);
            uint32 root_start = 0xFFFFFFFEU;
            uint32 root_len = 0;
            uint32 ppt_start = 0xFFFFFFFEU;
            uint32 ppt_len = 0;
            bool found_ppt = false;

            for (int off = 0; off + 128 <= dir_bytes.length; off += 128) {
                uint16 name_len = read_u16_le (dir_bytes, off + 64);
                uint8 obj_type = dir_bytes[off + 66];
                if (name_len < 2 || name_len > 64) continue;
                string name = utf16le_to_utf8 (dir_bytes, off, name_len - 2);
                uint32 s_sec = read_u32_le (dir_bytes, off + 116);
                uint32 s_len = read_u32_le (dir_bytes, off + 120);
                if (obj_type == 5) {
                    root_start = s_sec;
                    root_len = s_len;
                } else if (obj_type == 2 && name == "PowerPoint Document") {
                    ppt_start = s_sec;
                    ppt_len = s_len;
                    found_ppt = true;
                }
            }

            if (!found_ppt) {
                throw new OfficeInteropError.INVALID_ARCHIVE ("PowerPoint Document stream not found in .ppt");
            }

            uint8[] ppt_bytes;
            if (ppt_len < mini_cutoff && root_start != 0xFFFFFFFE) {
                uint8[] mini_stream = read_ole2_chain (bytes, fat, root_start, sec_size, (int) root_len);
                uint8[] minifat_raw = read_ole2_chain (bytes, fat, minifat_start, sec_size);
                var mf_list = new Gee.ArrayList<uint32> ();
                for (int off = 0; off + 4 <= minifat_raw.length; off += 4) {
                    mf_list.add (read_u32_le (minifat_raw, off));
                }
                ppt_bytes = read_ole2_minichain (mini_stream, mf_list.to_array (), ppt_start, mini_size, (int) ppt_len);
            } else {
                ppt_bytes = read_ole2_chain (bytes, fat, ppt_start, sec_size, (int) ppt_len);
            }

            var pres = new Presentation (EngineKind.CANVAS);
            pres.title = strip_ext (file.get_basename () ?? "Imported PPT");
            pres.slides.clear ();
            SlideModel? cur_slide = null;
            parse_ppt_records (ppt_bytes, 0, ppt_bytes.length, pres, ref cur_slide);

            if (pres.slides.size == 0) {
                pres.slides.add (new SlideModel ());
            }
            return pres;
        }

        private static string hex6 (string? color, string fallback = "1E1F24") {
            if (color == null) return fallback;
            string s = color.strip ();
            if (s.has_prefix ("#")) s = s.substring (1);
            if (s.length == 3) {
                s = "%c%c%c%c%c%c".printf (s[0], s[0], s[1], s[1], s[2], s[2]);
            }
            if (s.length >= 6) {
                string cand = s.substring (0, 6).up ();
                bool ok = true;
                for (int i = 0; i < 6; i++) {
                    if (!cand[i].isxdigit ()) { ok = false; break; }
                }
                if (ok) return cand;
            }
            return fallback;
        }

        private static string pptx_align (int justification) {
            switch (justification) {
                case 1: return "ctr";
                case 2: return "r";
                case 3: return "just";
                default: return "l";
            }
        }

        private static string pptx_prst_for_shape (CanvasItemModel item) {
            string kind = item.shape_kind.strip ().down ();
            if (kind == "ellipse" || kind == "circle" || kind == "oval") return "ellipse";
            if (kind == "triangle") return "triangle";
            if (kind == "diamond") return "diamond";
            if (kind == "arrow") return "rightArrow";
            if (kind == "star") return "star5";
            if (kind == "line") return "line";
            if (kind == "pill" || kind == "roundrect") return "roundRect";
            if (item.border_radius > 0) {
                double min_dim = double.min (item.width, item.height);
                if (item.border_radius >= (int) (min_dim / 2.0) && Math.fabs (item.width - item.height) < 10.0) {
                    return "ellipse";
                }
                return "roundRect";
            }
            return "rect";
        }

        private static string bytes_to_string (GLib.Bytes bytes) {
            unowned uint8[] raw = bytes.get_data ();
            var sb = new StringBuilder.sized (raw.length);
            foreach (uint8 b in raw) {
                if (b != 0) {
                    sb.append_c ((char) b);
                }
            }
            return sb.str;
        }

        private static double parse_odf_len (string? val, double fallback) {
            if (val == null) return fallback;
            string s = val.strip ().down ();
            double mult = 1.0;
            if (s.has_suffix ("cm")) {
                s = s.substring (0, s.length - 2).strip ();
                mult = 1.0;
            } else if (s.has_suffix ("mm")) {
                s = s.substring (0, s.length - 2).strip ();
                mult = 0.1;
            } else if (s.has_suffix ("in")) {
                s = s.substring (0, s.length - 2).strip ();
                mult = 2.54;
            } else if (s.has_suffix ("pt")) {
                s = s.substring (0, s.length - 2).strip ();
                mult = 2.54 / 72.0;
            } else if (s.has_suffix ("px")) {
                s = s.substring (0, s.length - 2).strip ();
                mult = 2.54 / 96.0;
            }
            double d = 0.0;
            return double.try_parse (s, out d) ? (d * mult) : fallback;
        }

        private static string ext_from_name (string path) {
            string lower = path.down ();
            if (lower.has_suffix (".jpg") || lower.has_suffix (".jpeg")) return "jpg";
            if (lower.has_suffix (".webp")) return "webp";
            if (lower.has_suffix (".svg")) return "svg";
            if (lower.has_suffix (".gif")) return "gif";
            return "png";
        }

        private static string strip_ext (string name) {
            int dot = name.last_index_of_char ('.');
            return (dot > 0) ? name.substring (0, dot) : name;
        }

        private static int extract_slide_num (string path) {
            string digits = "";
            for (int i = 0; i < path.length; i++) {
                if (path[i].isdigit ()) digits += path[i].to_string ();
            }
            return (digits.length > 0) ? int.parse (digits) : 0;
        }

        private static void clean_dir (string dir_path) {
            try {
                var dir = GLib.Dir.open (dir_path);
                string? name;
                while ((name = dir.read_name ()) != null) {
                    string full = Path.build_filename (dir_path, name);
                    if (FileUtils.test (full, FileTest.IS_DIR)) clean_dir (full);
                    else FileUtils.unlink (full);
                }
                DirUtils.remove (dir_path);
            } catch (GLib.Error e) {}
        }
    }
}
