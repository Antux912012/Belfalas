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
            string? path = file.get_path ();
            uint8[] raw;
            if (path == null) {
                file.load_contents (null, out raw, null);
            } else {
                file.load_contents (null, out raw, null);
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

            while (reader.next_header (out entry) == Archive.Result.OK) {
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
                result.map[name] = new GLib.Bytes (buf.data);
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
            tmp.move (target, GLib.FileCopyFlags.OVERWRITE, null, null);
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

        // ==================== ODP IMPORT & EXPORT ====================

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

            double page_w_cm = 28.0;
            double page_h_cm = 15.75;
            var dp_bg_map = new Gee.HashMap<string, string> ();

            if (zip.map.has_key ("styles.xml")) {
                string sxml = bytes_to_string (zip.map["styles.xml"]);
                int spos = 0;
                string cur_style_name = "";
                while (spos < sxml.length) {
                    int slt = sxml.index_of_char ('<', spos);
                    if (slt < 0) break;
                    int sgt = sxml.index_of_char ('>', slt);
                    if (sgt < 0) break;
                    string stag = sxml.substring (slt + 1, sgt - slt - 1).strip ();
                    spos = sgt + 1;
                    if (stag.has_suffix ("/")) stag = stag.substring (0, stag.length - 1).strip ();
                    string sname = stag.split (" ")[0];
                    if (sname == "style:page-layout-properties") {
                        double pw = parse_odf_len (extract_xml_attr (stag, "fo:page-width"), 0.0);
                        double ph = parse_odf_len (extract_xml_attr (stag, "fo:page-height"), 0.0);
                        if (pw > 0.0 && ph > 0.0) {
                            page_w_cm = pw;
                            page_h_cm = ph;
                            pres.aspect_ratio = aspect_ratio_from_dims (pw, ph);
                        }
                    } else if (sname == "style:style") {
                        cur_style_name = extract_xml_attr (stag, "style:name") ?? "";
                    } else if (sname == "style:drawing-page-properties" && cur_style_name.length > 0) {
                        string? fc = extract_xml_attr (stag, "draw:fill-color");
                        if (fc != null && fc.length > 0) {
                            dp_bg_map[cur_style_name] = fc;
                        }
                    }
                }
            }

            double scale = 1500.0 / page_h_cm;
            double min_x = pres.aspect_ratio.min_x ();

            SlideModel? cur_slide = null;
            double fx = 120.0, fy = 120.0, fw = 800.0, fh = 200.0;
            bool in_frame = false;
            bool in_textbox = false;
            bool in_notes = false;
            string cur_style_name = "";
            var text_buf = new StringBuilder ();
            var notes_buf = new StringBuilder ();

            string xml = bytes_to_string (content_bytes);
            int pos = 0;
            int len = xml.length;
            while (pos < len) {
                int lt = xml.index_of_char ('<', pos);
                if (lt < 0) break;
                if (in_textbox && lt > pos) {
                    text_buf.append (unescape_xml (xml.substring (pos, lt - pos)));
                }
                int gt = xml.index_of_char ('>', lt);
                if (gt < 0) break;
                string tag = xml.substring (lt + 1, gt - lt - 1).strip ();
                pos = gt + 1;
                if (tag.length == 0 || tag.has_prefix ("?") || tag.has_prefix ("!")) continue;

                bool self_closing = tag.has_suffix ("/");
                if (self_closing) tag = tag.substring (0, tag.length - 1).strip ();

                if (tag.has_prefix ("/")) {
                    string ename = tag.substring (1).strip ();
                    if (ename == "text:p" && in_textbox && text_buf.len > 0) {
                        text_buf.append_c ('\n');
                    } else if (ename == "draw:text-box" && in_textbox && cur_slide != null) {
                        string body = text_buf.str.strip ();
                        if (in_notes) {
                            if (body.length > 0) {
                                if (notes_buf.len > 0) notes_buf.append_c ('\n');
                                notes_buf.append (body);
                            }
                        } else if (body.length > 0) {
                            var item = new CanvasItemModel (CanvasItemType.TEXT);
                            item.x = fx; item.y = fy; item.width = fw; item.height = fh;
                            item.text = body;
                            item.color = "#1E1F24";
                            item.font_size = 24;
                            item.justification = 0;
                            cur_slide.items.add (item);
                        }
                        in_textbox = false;
                    } else if (ename == "draw:frame") {
                        in_frame = false;
                    } else if (ename == "presentation:notes") {
                        if (cur_slide != null && notes_buf.len > 0) {
                            cur_slide.notes = notes_buf.str.strip ();
                        }
                        notes_buf.truncate (0);
                        in_notes = false;
                    }
                } else {
                    string ename = tag.split (" ")[0];
                    if (ename == "style:style") {
                        cur_style_name = extract_xml_attr (tag, "style:name") ?? "";
                    } else if (ename == "style:drawing-page-properties" && cur_style_name.length > 0) {
                        string? fc = extract_xml_attr (tag, "draw:fill-color");
                        if (fc != null && fc.length > 0) {
                            dp_bg_map[cur_style_name] = fc;
                        }
                    } else if (ename == "draw:page") {
                        cur_slide = new SlideModel ();
                        string? sname = extract_xml_attr (tag, "draw:style-name");
                        if (sname != null && dp_bg_map.has_key (sname)) {
                            cur_slide.background_color = dp_bg_map[sname];
                        } else {
                            cur_slide.background_color = "#FFFFFF";
                        }
                        pres.slides.add (cur_slide);
                    } else if (ename == "presentation:notes") {
                        if (!self_closing) {
                            in_notes = true;
                            notes_buf.truncate (0);
                        }
                    } else if (ename == "draw:frame" && cur_slide != null) {
                        in_frame = true;
                        fx = parse_odf_len (extract_xml_attr (tag, "svg:x"), 2.0) * scale + min_x;
                        fy = parse_odf_len (extract_xml_attr (tag, "svg:y"), 2.0) * scale;
                        fw = double.max (120.0, parse_odf_len (extract_xml_attr (tag, "svg:width"), 20.0) * scale);
                        fh = double.max (60.0, parse_odf_len (extract_xml_attr (tag, "svg:height"), 6.0) * scale);
                    } else if (ename == "draw:text-box" && in_frame) {
                        in_textbox = true;
                        text_buf.truncate (0);
                    } else if (ename == "draw:image" && in_frame && !in_notes && cur_slide != null) {
                        string? href = extract_xml_attr (tag, "xlink:href");
                        if (href != null) {
                            string norm = href.strip ();
                            if (norm.has_prefix ("./")) norm = norm.substring (2);
                            if (norm.has_prefix ("/")) norm = norm.substring (1);
                            norm = GLib.Uri.unescape_string (norm) ?? norm;
                            if (zip.map.has_key (norm)) {
                                string ext = ext_from_name (norm);
                                var asset = pres.assets.add_bytes (zip.map[norm], ext);
                                if (asset != null) {
                                    var img = new CanvasItemModel (CanvasItemType.IMAGE);
                                    img.x = fx; img.y = fy; img.width = fw; img.height = fh;
                                    img.asset_id = asset.id;
                                    cur_slide.items.add (img);
                                }
                            }
                        }
                    } else if ((ename == "draw:custom-shape" || ename == "draw:rect") && !in_notes && cur_slide != null) {
                        double sx = parse_odf_len (extract_xml_attr (tag, "svg:x"), 2.0) * scale + min_x;
                        double sy = parse_odf_len (extract_xml_attr (tag, "svg:y"), 2.0) * scale;
                        double sw = double.max (60.0, parse_odf_len (extract_xml_attr (tag, "svg:width"), 8.0) * scale);
                        double sh = double.max (60.0, parse_odf_len (extract_xml_attr (tag, "svg:height"), 6.0) * scale);
                        string fill = extract_xml_attr (tag, "draw:fill-color") ?? "#3584E4";
                        var shape = new CanvasItemModel (CanvasItemType.SHAPE);
                        shape.x = sx;
                        shape.y = sy;
                        shape.width = sw;
                        shape.height = sh;
                        shape.background_color = fill;
                        if (ename == "draw:custom-shape" && tag.contains ("round")) {
                            shape.border_radius = 16;
                        }
                        cur_slide.items.add (shape);
                    }
                    if (self_closing && ename == "draw:frame") {
                        in_frame = false;
                    }
                }
            }

            if (pres.slides.size == 0) {
                pres.slides.add (new SlideModel ());
            }
            return pres;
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
            var body_xml = new StringBuilder ();

            if (pres.engine == EngineKind.CANVAS) {
                for (int i = 0; i < pres.slides.size; i++) {
                    var slide = pres.slides[i];
                    string bg_hex = "#" + hex6 (slide.background_color, "FFFFFF");
                    auto_styles.append_printf ("<style:style style:name=\"dp%d\" style:family=\"drawing-page\"><style:drawing-page-properties draw:fill=\"solid\" draw:fill-color=\"%s\"/></style:style>\n", i + 1, bg_hex);
                    body_xml.append_printf ("<draw:page draw:name=\"Slide%d\" draw:style-name=\"dp%d\" draw:master-page-name=\"Default\">\n", i + 1, i + 1);
                    foreach (var item in slide.items) {
                        double x_cm = (item.x - min_x) / scale;
                        double y_cm = item.y / scale;
                        double w_cm = double.max (1.5, item.width / scale);
                        double h_cm = double.max (1.0, item.height / scale);
                        if (item.item_type == CanvasItemType.TEXT) {
                            body_xml.append_printf ("<draw:frame svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\"><draw:text-box><text:p>%s</text:p></draw:text-box></draw:frame>\n",
                                x_cm, y_cm, w_cm, h_cm, GLib.Markup.escape_text (item.text));
                        } else if (item.item_type == CanvasItemType.SHAPE) {
                            string fill_hex = "#" + hex6 (item.background_color, "3584E4");
                            string dtype = (item.border_radius > 0) ? "round-rectangle" : "rectangle";
                            body_xml.append_printf ("<draw:custom-shape svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\" draw:fill=\"solid\" draw:fill-color=\"%s\"><draw:enhanced-geometry draw:type=\"%s\"/></draw:custom-shape>\n",
                                x_cm, y_cm, w_cm, h_cm, fill_hex, dtype);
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
                                body_xml.append_printf ("<draw:frame svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\"><draw:image xlink:href=\"%s\" xlink:type=\"simple\"/></draw:frame>\n",
                                    x_cm, y_cm, w_cm, h_cm, esc_pic);
                            }
                        }
                    }
                    if (slide.notes.strip ().length > 0) {
                        body_xml.append_printf ("<presentation:notes><draw:frame svg:x=\"2cm\" svg:y=\"12cm\" svg:width=\"17cm\" svg:height=\"10cm\"><draw:text-box><text:p>%s</text:p></draw:text-box></draw:frame></presentation:notes>\n",
                            GLib.Markup.escape_text (slide.notes));
                    }
                    body_xml.append ("</draw:page>\n");
                }
            } else {
                body_xml.append_printf ("<draw:page draw:name=\"Slide1\" draw:master-page-name=\"Default\"><draw:frame svg:x=\"2cm\" svg:y=\"2cm\" svg:width=\"24cm\" svg:height=\"12cm\"><draw:text-box><text:p>%s</text:p></draw:text-box></draw:frame></draw:page>\n",
                    GLib.Markup.escape_text (pres.title));
            }

            var content = new StringBuilder ();
            content.append ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
            content.append ("<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:style=\"urn:oasis:names:tc:opendocument:xmlns:style:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:svg=\"urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" xmlns:presentation=\"urn:oasis:names:tc:opendocument:xmlns:presentation:1.0\" office:version=\"1.2\">\n");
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

        public static Presentation import_pptx (GLib.File file) throws GLib.Error {
            var zip = read_zip_safe (file);
            var pres = new Presentation (EngineKind.CANVAS);
            pres.slides.clear ();
            pres.title = strip_ext (file.get_basename () ?? "Presentation");
            pres.suggested_filename = pres.title + ".belfalas";
            pres.save_file = null;

            double emu_w = 12192000.0;
            double emu_h = 6858000.0;
            if (zip.map.has_key ("ppt/presentation.xml")) {
                string pxml = bytes_to_string (zip.map["ppt/presentation.xml"]);
                int ppos = 0;
                while (ppos < pxml.length) {
                    int plt = pxml.index_of_char ('<', ppos);
                    if (plt < 0) break;
                    int pgt = pxml.index_of_char ('>', plt);
                    if (pgt < 0) break;
                    string ptag = pxml.substring (plt + 1, pgt - plt - 1).strip ();
                    ppos = pgt + 1;
                    if (ptag.has_suffix ("/")) ptag = ptag.substring (0, ptag.length - 1).strip ();
                    if (ptag.split (" ")[0] == "p:sldSz") {
                        string? scx = extract_xml_attr (ptag, "cx");
                        string? scy = extract_xml_attr (ptag, "cy");
                        int64 cx_val = 0, cy_val = 0;
                        if (scx != null && scy != null && int64.try_parse (scx, out cx_val) && int64.try_parse (scy, out cy_val) && cx_val > 0 && cy_val > 0) {
                            emu_w = (double) cx_val;
                            emu_h = (double) cy_val;
                            pres.aspect_ratio = aspect_ratio_from_dims (emu_w, emu_h);
                        }
                        break;
                    }
                }
            }
            double emu_scale = 1500.0 / emu_h;
            double min_x = pres.aspect_ratio.min_x ();

            var slide_keys = new Gee.ArrayList<string> ();
            foreach (string k in zip.map.keys) {
                if (k.has_prefix ("ppt/slides/slide") && k.has_suffix (".xml")) {
                    slide_keys.add (k);
                }
            }
            slide_keys.sort ((a, b) => extract_slide_num (a) - extract_slide_num (b));

            foreach (string skey in slide_keys) {
                var slide = new SlideModel ();
                slide.background_color = "#FFFFFF";
                var sbytes = zip.map[skey];
                string xml = bytes_to_string (sbytes);

                string slide_base = Path.get_basename (skey);
                string rels_key = "ppt/slides/_rels/" + slide_base + ".rels";
                var rels_map = new Gee.HashMap<string, string> ();
                string? notes_key = null;
                if (zip.map.has_key (rels_key)) {
                    string rxml = bytes_to_string (zip.map[rels_key]);
                    int rpos = 0;
                    while (rpos < rxml.length) {
                        int rlt = rxml.index_of_char ('<', rpos);
                        if (rlt < 0) break;
                        int rgt = rxml.index_of_char ('>', rlt);
                        if (rgt < 0) break;
                        string rtag = rxml.substring (rlt + 1, rgt - rlt - 1).strip ();
                        rpos = rgt + 1;
                        if (rtag.has_prefix ("Relationship ")) {
                            string? rid = extract_xml_attr (rtag, "Id");
                            string? target = extract_xml_attr (rtag, "Target");
                            string? rtype = extract_xml_attr (rtag, "Type");
                            if (rid != null && target != null) {
                                string resolved = GLib.Uri.unescape_string (target) ?? target;
                                if (resolved.has_prefix ("../")) {
                                    resolved = "ppt/" + resolved.substring (3);
                                } else if (resolved.has_prefix ("/")) {
                                    resolved = resolved.substring (1);
                                } else if (!resolved.has_prefix ("ppt/")) {
                                    resolved = "ppt/slides/" + resolved;
                                }
                                rels_map[rid] = resolved;
                                if ((rtype != null && rtype.contains ("notesSlide")) || resolved.contains ("notesSlides/")) {
                                    notes_key = resolved;
                                }
                            }
                        }
                    }
                }

                if (notes_key != null && zip.map.has_key (notes_key)) {
                    slide.notes = parse_pptx_notes_xml (bytes_to_string (zip.map[notes_key]));
                }

                // Collect shape text runs, transforms, fills, tables, and images cleanly
                bool in_t = false;
                bool in_txbody = false;
                bool in_bg = false;
                bool in_tbl = false;
                bool in_grp_sp_pr = false;
                var cur_text = new StringBuilder ();
                int shape_idx = 0;
                bool has_xfrm = false;
                int64 xfrm_x = 0, xfrm_y = 0, xfrm_cx = 0, xfrm_cy = 0;
                string? pic_embed_id = null;
                string? fill_hex = null;
                string? text_color_hex = null;
                int text_font_pt = 0;

                int pos = 0;
                int len = xml.length;
                while (pos < len) {
                    int lt = xml.index_of_char ('<', pos);
                    if (lt < 0) break;
                    if (in_t && lt > pos) {
                        cur_text.append (unescape_xml (xml.substring (pos, lt - pos)));
                    }
                    int gt = xml.index_of_char ('>', lt);
                    if (gt < 0) break;
                    string tag = xml.substring (lt + 1, gt - lt - 1).strip ();
                    pos = gt + 1;
                    if (tag.length == 0 || tag.has_prefix ("?") || tag.has_prefix ("!")) continue;

                    bool self_closing = tag.has_suffix ("/");
                    string clean_tag = self_closing ? tag.substring (0, tag.length - 1).strip () : tag;

                    if (clean_tag.has_prefix ("/")) {
                        string ename = clean_tag.substring (1).strip ();
                        if (ename == "a:t") {
                            in_t = false;
                        } else if (ename == "p:txBody") {
                            in_txbody = false;
                        } else if (ename == "p:bg") {
                            in_bg = false;
                        } else if (ename == "p:grpSpPr") {
                            in_grp_sp_pr = false;
                        } else if (ename == "a:tc" && in_tbl) {
                            cur_text.append_c ('\t');
                        } else if (ename == "a:tr" && in_tbl) {
                            cur_text.append_c ('\n');
                        } else if (ename == "a:tbl") {
                            string tbl_body = cur_text.str.strip ();
                            if (tbl_body.length > 0) {
                                var item = new CanvasItemModel (CanvasItemType.TEXT);
                                item.x = has_xfrm ? ((double) xfrm_x * emu_scale + min_x) : (min_x + 120.0);
                                item.y = has_xfrm ? ((double) xfrm_y * emu_scale) : 200.0;
                                item.width = has_xfrm ? double.max (120.0, (double) xfrm_cx * emu_scale) : 1400.0;
                                item.height = has_xfrm ? double.max (80.0, (double) xfrm_cy * emu_scale) : 400.0;
                                item.text = tbl_body;
                                item.color = (text_color_hex != null) ? ("#" + text_color_hex) : "#1E1F24";
                                item.font_size = (text_font_pt > 0) ? text_font_pt : 18;
                                item.justification = 0;
                                slide.items.add (item);
                            }
                            cur_text.truncate (0);
                            in_tbl = false;
                        } else if (ename == "a:p" && !in_tbl && cur_text.len > 0) {
                            cur_text.append_c ('\n');
                        } else if (ename == "p:sp") {
                            double vx = has_xfrm ? ((double) xfrm_x * emu_scale + min_x) : (min_x + 120.0);
                            double vy = has_xfrm ? ((double) xfrm_y * emu_scale) : (180.0 + shape_idx * 320.0);
                            double vw = has_xfrm ? double.max (40.0, (double) xfrm_cx * emu_scale) : 2200.0;
                            double vh = has_xfrm ? double.max (40.0, (double) xfrm_cy * emu_scale) : 280.0;
                            string body = cur_text.str.strip ();
                            if (body.length > 0) {
                                var item = new CanvasItemModel (CanvasItemType.TEXT);
                                item.x = vx;
                                item.y = vy;
                                item.width = vw;
                                item.height = vh;
                                item.text = body;
                                item.color = (text_color_hex != null) ? ("#" + text_color_hex) : "#1E1F24";
                                item.font_size = (text_font_pt > 0) ? text_font_pt : ((shape_idx == 0) ? 34 : 22);
                                item.justification = 0;
                                slide.items.add (item);
                                shape_idx++;
                            } else if (has_xfrm && fill_hex != null) {
                                var shape = new CanvasItemModel (CanvasItemType.SHAPE);
                                shape.x = vx;
                                shape.y = vy;
                                shape.width = vw;
                                shape.height = vh;
                                shape.background_color = "#" + fill_hex;
                                slide.items.add (shape);
                            }
                        } else if (ename == "p:pic") {
                            if (pic_embed_id != null && rels_map.has_key (pic_embed_id)) {
                                string media_key = rels_map[pic_embed_id];
                                if (zip.map.has_key (media_key)) {
                                    var asset = pres.assets.add_bytes (zip.map[media_key], ext_from_name (media_key));
                                    if (asset != null) {
                                        var img = new CanvasItemModel (CanvasItemType.IMAGE);
                                        img.x = has_xfrm ? ((double) xfrm_x * emu_scale + min_x) : (min_x + 100.0);
                                        img.y = has_xfrm ? ((double) xfrm_y * emu_scale) : 100.0;
                                        img.width = has_xfrm ? double.max (40.0, (double) xfrm_cx * emu_scale) : 800.0;
                                        img.height = has_xfrm ? double.max (40.0, (double) xfrm_cy * emu_scale) : 600.0;
                                        img.asset_id = asset.id;
                                        slide.items.add (img);
                                    }
                                }
                            }
                        }
                    } else {
                        string ename = clean_tag.split (" ")[0];
                        if (ename == "p:bg") {
                            if (!self_closing) in_bg = true;
                        } else if (ename == "p:grpSpPr") {
                            if (!self_closing) in_grp_sp_pr = true;
                        } else if (ename == "p:sp" || ename == "p:pic" || ename == "p:graphicFrame") {
                            cur_text.truncate (0);
                            has_xfrm = false;
                            xfrm_x = 0; xfrm_y = 0; xfrm_cx = 0; xfrm_cy = 0;
                            pic_embed_id = null;
                            fill_hex = null;
                            text_color_hex = null;
                            text_font_pt = 0;
                            in_txbody = false;
                        } else if (ename == "a:tbl") {
                            if (!self_closing) {
                                in_tbl = true;
                                cur_text.truncate (0);
                            }
                        } else if (ename == "p:txBody") {
                            if (!self_closing) in_txbody = true;
                        } else if (ename == "a:t") {
                            if (!self_closing) in_t = true;
                        } else if (ename == "a:br" && (in_txbody || in_tbl)) {
                            cur_text.append_c ('\n');
                        } else if (ename == "a:rPr" && (in_txbody || in_tbl)) {
                            string? sz_attr = extract_xml_attr (clean_tag, "sz");
                            int sz_val = 0;
                            if (sz_attr != null && int.try_parse (sz_attr, out sz_val) && sz_val >= 400 && text_font_pt == 0) {
                                text_font_pt = (sz_val / 100).clamp (6, 200);
                            }
                        } else if (ename == "a:off" && !in_grp_sp_pr) {
                            string? ax = extract_xml_attr (clean_tag, "x");
                            string? ay = extract_xml_attr (clean_tag, "y");
                            if (ax != null) int64.try_parse (ax, out xfrm_x);
                            if (ay != null) int64.try_parse (ay, out xfrm_y);
                            has_xfrm = true;
                        } else if (ename == "a:ext" && !in_grp_sp_pr) {
                            string? acx = extract_xml_attr (clean_tag, "cx");
                            string? acy = extract_xml_attr (clean_tag, "cy");
                            if (acx != null) int64.try_parse (acx, out xfrm_cx);
                            if (acy != null) int64.try_parse (acy, out xfrm_cy);
                            has_xfrm = true;
                        } else if (ename == "a:blip") {
                            pic_embed_id = extract_xml_attr (clean_tag, "r:embed");
                        } else if (ename == "a:srgbClr") {
                            string? val = extract_xml_attr (clean_tag, "val");
                            if (val != null && val.length >= 6) {
                                if (in_bg) {
                                    slide.background_color = "#" + val;
                                } else if (in_txbody || in_tbl) {
                                    if (text_color_hex == null) text_color_hex = val;
                                } else if (fill_hex == null) {
                                    fill_hex = val;
                                }
                            }
                        }
                    }
                }
                pres.slides.add (slide);
            }

            if (pres.slides.size == 0) {
                pres.slides.add (new SlideModel ());
            }
            return pres;
        }

        private static string parse_pptx_notes_xml (string xml) {
            var sb = new StringBuilder ();
            bool in_t = false;
            bool in_txbody = false;
            int pos = 0;
            int len = xml.length;
            while (pos < len) {
                int lt = xml.index_of_char ('<', pos);
                if (lt < 0) break;
                if (in_t && lt > pos) {
                    sb.append (unescape_xml (xml.substring (pos, lt - pos)));
                }
                int gt = xml.index_of_char ('>', lt);
                if (gt < 0) break;
                string tag = xml.substring (lt + 1, gt - lt - 1).strip ();
                pos = gt + 1;
                if (tag.length == 0 || tag.has_prefix ("?") || tag.has_prefix ("!")) continue;
                bool self_closing = tag.has_suffix ("/");
                string clean_tag = self_closing ? tag.substring (0, tag.length - 1).strip () : tag;
                if (clean_tag.has_prefix ("/")) {
                    string ename = clean_tag.substring (1).strip ();
                    if (ename == "a:t") in_t = false;
                    else if (ename == "p:txBody") in_txbody = false;
                    else if (ename == "a:p" && in_txbody && sb.len > 0) sb.append_c ('\n');
                } else {
                    string ename = clean_tag.split (" ")[0];
                    if (ename == "p:txBody" && !self_closing) in_txbody = true;
                    else if (ename == "a:t" && !self_closing && in_txbody) in_t = true;
                    else if (ename == "a:br" && in_txbody) sb.append_c ('\n');
                }
            }
            return sb.str.strip ();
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
                        int64 ew = (int64) double.max (914400.0, item.width * emu_scale);
                        int64 eh = (int64) double.max (457200.0, item.height * emu_scale);

                        if (item.item_type == CanvasItemType.TEXT) {
                            string[] lines = item.text.split ("\n");
                            var paras = new StringBuilder ();
                            string algn = pptx_align (item.justification);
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
                            sxml.append_printf ("<p:sp><p:nvSpPr><p:cNvPr id=\"%d\" name=\"Text%d\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"%lld\" y=\"%lld\"/><a:ext cx=\"%lld\" cy=\"%lld\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/>%s</p:txBody></p:sp>\n",
                                sp_id, sp_id, ex, ey, ew, eh, paras.str);
                            sp_id++;
                        } else if (item.item_type == CanvasItemType.SHAPE) {
                            string prst = pptx_prst_for_shape (item);
                            string fill_hex = hex6 (item.background_color, "3584E4");
                            sxml.append_printf ("<p:sp><p:nvSpPr><p:cNvPr id=\"%d\" name=\"Shape%d\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"%lld\" y=\"%lld\"/><a:ext cx=\"%lld\" cy=\"%lld\"/></a:xfrm><a:prstGeom prst=\"%s\"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val=\"%s\"/></a:solidFill></p:spPr></p:sp>\n",
                                sp_id, sp_id, ex, ey, ew, eh, prst, fill_hex);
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

        public static Presentation import_ppt (GLib.File file) throws GLib.Error {
            string? soffice = Environment.find_program_in_path ("soffice");
            if (soffice == null || FileUtils.test ("/.flatpak-info", FileTest.EXISTS)) {
                return import_ppt_ole2 (file);
            }
            string workdir = DirUtils.mkdtemp (Path.build_filename (Environment.get_tmp_dir (), "belfalas-ppt-XXXXXX"));
            try {
                string? src_path = file.get_path ();
                if (src_path == null) throw new OfficeInteropError.INVALID_ARCHIVE ("Cannot read .ppt path");
                var proc = new GLib.Subprocess (GLib.SubprocessFlags.NONE, soffice, "--headless", "--convert-to", "pptx", "--outdir", workdir, src_path);
                proc.wait_check ();
                string stem = strip_ext (file.get_basename () ?? "deck");
                var converted = GLib.File.new_for_path (Path.build_filename (workdir, stem + ".pptx"));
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
                var tmp_pptx = GLib.File.new_for_path (Path.build_filename (workdir, "deck.pptx"));
                export_pptx (pres, tmp_pptx);
                var proc = new GLib.Subprocess (GLib.SubprocessFlags.NONE, soffice, "--headless", "--convert-to", "ppt", "--outdir", workdir, tmp_pptx.get_path ());
                proc.wait_check ();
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
                string[] parts = md.split ("\n---\n");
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
            if (item.border_radius > 0) {
                double min_dim = double.min (item.width, item.height);
                if (item.border_radius >= (int) (min_dim / 2.0) && Math.fabs (item.width - item.height) < 10.0) {
                    return "ellipse";
                }
                return "roundRect";
            }
            return "rect";
        }

        private static string? extract_xml_attr (string tag, string attr_name) {
            string pat_dq = attr_name + "=\"";
            int idx = tag.index_of (pat_dq);
            if (idx >= 0) {
                int start = idx + pat_dq.length;
                int end = tag.index_of_char ('"', start);
                if (end >= 0) return tag.substring (start, end - start);
            }
            string pat_sq = attr_name + "='";
            idx = tag.index_of (pat_sq);
            if (idx >= 0) {
                int start = idx + pat_sq.length;
                int end = tag.index_of_char ('\'', start);
                if (end >= 0) return tag.substring (start, end - start);
            }
            return null;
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

        private static string unescape_xml (string s) {
            if (!s.contains ("&")) return s;
            var sb = new StringBuilder.sized (s.length);
            int i = 0;
            int len = s.length;
            while (i < len) {
                if (s[i] == '&') {
                    int semi = s.index_of_char (';', i + 1);
                    if (semi > i && semi - i <= 10) {
                        string ent = s.substring (i + 1, semi - i - 1);
                        if (ent == "lt") { sb.append_c ('<'); i = semi + 1; continue; }
                        if (ent == "gt") { sb.append_c ('>'); i = semi + 1; continue; }
                        if (ent == "amp") { sb.append_c ('&'); i = semi + 1; continue; }
                        if (ent == "quot") { sb.append_c ('"'); i = semi + 1; continue; }
                        if (ent == "apos") { sb.append_c ('\''); i = semi + 1; continue; }
                        if (ent.has_prefix ("#x") || ent.has_prefix ("#X")) {
                            uint64 cp = 0;
                            if (uint64.try_parse (ent.substring (2), out cp, null, 16) && cp > 0 && cp <= 0x10FFFF) {
                                sb.append_unichar ((unichar) cp);
                                i = semi + 1;
                                continue;
                            }
                        } else if (ent.has_prefix ("#")) {
                            uint64 cp = 0;
                            if (uint64.try_parse (ent.substring (1), out cp, null, 10) && cp > 0 && cp <= 0x10FFFF) {
                                sb.append_unichar ((unichar) cp);
                                i = semi + 1;
                                continue;
                            }
                        }
                    }
                }
                sb.append_c (s[i]);
                i++;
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
