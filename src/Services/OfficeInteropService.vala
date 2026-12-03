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

            SlideModel? cur_slide = null;
            double fx = 120.0, fy = 120.0, fw = 800.0, fh = 200.0;
            bool in_frame = false;
            bool in_textbox = false;
            var text_buf = new StringBuilder ();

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
                        if (body.length > 0) {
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
                    }
                } else {
                    string ename = tag.split (" ")[0];
                    if (ename == "draw:page") {
                        cur_slide = new SlideModel ();
                        cur_slide.background_color = "#FFFFFF";
                        pres.slides.add (cur_slide);
                    } else if (ename == "draw:frame" && cur_slide != null) {
                        in_frame = true;
                        fx = parse_odf_len (extract_xml_attr (tag, "svg:x"), 2.0) * 53.0;
                        fy = parse_odf_len (extract_xml_attr (tag, "svg:y"), 2.0) * 53.0;
                        fw = double.max (120.0, parse_odf_len (extract_xml_attr (tag, "svg:width"), 20.0) * 53.0);
                        fh = double.max (60.0, parse_odf_len (extract_xml_attr (tag, "svg:height"), 6.0) * 53.0);
                    } else if (ename == "draw:text-box" && in_frame) {
                        in_textbox = true;
                        text_buf.truncate (0);
                    } else if (ename == "draw:image" && in_frame && cur_slide != null) {
                        string? href = extract_xml_attr (tag, "xlink:href");
                        if (href != null && zip.map.has_key (href)) {
                            string ext = ext_from_name (href);
                            var asset = pres.assets.add_bytes (zip.map[href], ext);
                            var img = new CanvasItemModel (CanvasItemType.IMAGE);
                            img.x = fx; img.y = fy; img.width = fw; img.height = fh;
                            img.asset_id = asset.id;
                            cur_slide.items.add (img);
                        }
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

            var content = new StringBuilder ();
            content.append ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
            content.append ("<office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:draw=\"urn:oasis:names:tc:opendocument:xmlns:drawing:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:svg=\"urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" office:version=\"1.2\">\n");
            content.append ("<office:body><office:presentation>\n");

            if (pres.engine == EngineKind.CANVAS) {
                for (int i = 0; i < pres.slides.size; i++) {
                    var slide = pres.slides[i];
                    content.append_printf ("<draw:page draw:name=\"Slide%d\" draw:master-page-name=\"Default\">\n", i + 1);
                    foreach (var item in slide.items) {
                        double x_cm = (item.x + 600.0) / 80.0;
                        double y_cm = item.y / 80.0;
                        double w_cm = double.max (2.0, item.width / 80.0);
                        double h_cm = double.max (1.5, item.height / 80.0);
                        if (item.item_type == CanvasItemType.TEXT) {
                            content.append_printf ("<draw:frame svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\"><draw:text-box><text:p>%s</text:p></draw:text-box></draw:frame>\n",
                                x_cm, y_cm, w_cm, h_cm, GLib.Markup.escape_text (item.text));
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
                                content.append_printf ("<draw:frame svg:x=\"%.2fcm\" svg:y=\"%.2fcm\" svg:width=\"%.2fcm\" svg:height=\"%.2fcm\"><draw:image xlink:href=\"%s\" xlink:type=\"simple\"/></draw:frame>\n",
                                    x_cm, y_cm, w_cm, h_cm, esc_pic);
                            }
                        }
                    }
                    content.append ("</draw:page>\n");
                }
            } else {
                content.append_printf ("<draw:page draw:name=\"Slide1\" draw:master-page-name=\"Default\"><draw:frame svg:x=\"2cm\" svg:y=\"2cm\" svg:width=\"24cm\" svg:height=\"12cm\"><draw:text-box><text:p>%s</text:p></draw:text-box></draw:frame></draw:page>\n",
                    GLib.Markup.escape_text (pres.title));
            }

            content.append ("</office:presentation></office:body></office:document-content>\n");
            manifest.append ("</manifest:manifest>\n");

            string styles = """<?xml version="1.0" encoding="UTF-8"?>
<office:document-styles xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" office:version="1.2">
<office:automatic-styles><style:page-layout style:name="PM1"><style:page-layout-properties fo:page-width="28cm" fo:page-height="15.75cm" style:print-orientation="landscape"/></style:page-layout></office:automatic-styles>
<office:master-styles><style:master-page style:name="Default" style:page-layout-name="PM1"/></office:master-styles>
</office:document-styles>""";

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

                // Collect shape text runs cleanly
                bool in_t = false;
                var cur_text = new StringBuilder ();
                int shape_idx = 0;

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

                    if (tag.has_prefix ("/")) {
                        string ename = tag.substring (1).strip ();
                        if (ename == "a:t") {
                            in_t = false;
                        } else if (ename == "a:p" && cur_text.len > 0) {
                            cur_text.append_c ('\n');
                        } else if (ename == "p:sp") {
                            string body = cur_text.str.strip ();
                            if (body.length > 0) {
                                var item = new CanvasItemModel (CanvasItemType.TEXT);
                                item.x = -350.0;
                                item.y = 180.0 + shape_idx * 320.0;
                                item.width = 2200.0;
                                item.height = 280.0;
                                item.text = body;
                                item.color = "#1E1F24";
                                item.font_size = (shape_idx == 0) ? 34 : 22;
                                item.justification = 0;
                                slide.items.add (item);
                                shape_idx++;
                            }
                        }
                    } else if (!tag.has_suffix ("/")) {
                        string ename = tag.split (" ")[0];
                        if (ename == "p:sp") cur_text.truncate (0);
                        else if (ename == "a:t") in_t = true;
                    }
                }
                pres.slides.add (slide);
            }

            if (pres.slides.size == 0) {
                pres.slides.add (new SlideModel ());
            }
            return pres;
        }

        public static void export_pptx (Presentation pres, GLib.File dest) throws GLib.Error {
            var entries = new Gee.HashMap<string, GLib.Bytes> ();
            var order = new Gee.ArrayList<string> ();

            int slide_count = (pres.engine == EngineKind.CANVAS) ? int.max (1, pres.slides.size) : 1;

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
            pres_xml.append ("</p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\" type=\"screen16x9\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>");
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

            for (int i = 0; i < slide_count; i++) {
                var sxml = new StringBuilder ();
                sxml.append ("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<p:sld xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>\n");
                if (pres.engine == EngineKind.CANVAS && i < pres.slides.size) {
                    int sp_id = 2;
                    foreach (var item in pres.slides[i].items) {
                        if (item.item_type == CanvasItemType.TEXT) {
                            int64 ex = (int64) ((item.x + 600.0) * 4572.0);
                            int64 ey = (int64) (item.y * 4572.0);
                            int64 ew = (int64) double.max (914400.0, item.width * 4572.0);
                            int64 eh = (int64) double.max (457200.0, item.height * 4572.0);
                            string[] lines = item.text.split ("\n");
                            var paras = new StringBuilder ();
                            foreach (string line in lines) {
                                paras.append_printf ("<a:p><a:r><a:rPr sz=\"%d\"/><a:t>%s</a:t></a:r></a:p>",
                                    item.font_size * 100, GLib.Markup.escape_text (line));
                            }
                            if (lines.length == 0) {
                                paras.append_printf ("<a:p><a:r><a:rPr sz=\"%d\"/><a:t></a:t></a:r></a:p>", item.font_size * 100);
                            }
                            sxml.append_printf ("<p:sp><p:nvSpPr><p:cNvPr id=\"%d\" name=\"Text%d\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"%lld\" y=\"%lld\"/><a:ext cx=\"%lld\" cy=\"%lld\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/>%s</p:txBody></p:sp>\n",
                                sp_id, sp_id, ex, ey, ew, eh, paras.str);
                            sp_id++;
                        }
                    }
                }
                sxml.append ("</p:spTree></p:cSld></p:sld>");
                string path = "ppt/slides/slide%d.xml".printf (i + 1);
                order.add (path);
                entries[path] = new GLib.Bytes (sxml.str.data);
                string rels_path = "ppt/slides/_rels/slide%d.xml.rels".printf (i + 1);
                order.add (rels_path);
                entries[rels_path] = new GLib.Bytes ("""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/></Relationships>""".data);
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
                    var slide = new SlideModel ();
                    var img = new CanvasItemModel (CanvasItemType.IMAGE);
                    img.x = -583.0; img.y = 0.0; img.width = 2666.0; img.height = 1500.0;
                    img.asset_id = asset.id;
                    slide.items.add (img);
                    pres.slides.add (slide);
                }
            } else if (zip.map.has_key ("preview.jpg") || zip.map.has_key ("QuickLook/Thumbnail.jpg")) {
                var jbytes = zip.map["preview.jpg"] ?? zip.map["QuickLook/Thumbnail.jpg"];
                var asset = pres.assets.add_bytes (jbytes, "jpg", "image/jpeg");
                var slide = new SlideModel ();
                var img = new CanvasItemModel (CanvasItemType.IMAGE);
                img.x = -583.0; img.y = 0.0; img.width = 2666.0; img.height = 1500.0;
                img.asset_id = asset.id;
                slide.items.add (img);
                pres.slides.add (slide);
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

        // ==================== LEGACY .PPT (VIA LIBREOFFICE IF AVAILABLE) ====================

        public static Presentation import_ppt (GLib.File file) throws GLib.Error {
            string? soffice = Environment.find_program_in_path ("soffice");
            if (soffice == null) {
                throw new OfficeInteropError.TOOL_MISSING ("Legacy .ppt binary files require LibreOffice (soffice). Convert to .pptx or .odp for native import.");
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
            } finally {
                clean_dir (workdir);
            }
        }

        public static void export_ppt (Presentation pres, GLib.File dest) throws GLib.Error {
            string? soffice = Environment.find_program_in_path ("soffice");
            if (soffice == null) {
                throw new OfficeInteropError.TOOL_MISSING ("Legacy .ppt export requires LibreOffice (soffice). Export as .pptx or .odp natively instead.");
            }
            string workdir = DirUtils.mkdtemp (Path.build_filename (Environment.get_tmp_dir (), "belfalas-ppt-out-XXXXXX"));
            try {
                var tmp_pptx = GLib.File.new_for_path (Path.build_filename (workdir, "deck.pptx"));
                export_pptx (pres, tmp_pptx);
                var proc = new GLib.Subprocess (GLib.SubprocessFlags.NONE, soffice, "--headless", "--convert-to", "ppt", "--outdir", workdir, tmp_pptx.get_path ());
                proc.wait_check ();
                var out_ppt = GLib.File.new_for_path (Path.build_filename (workdir, "deck.ppt"));
                out_ppt.copy (dest, GLib.FileCopyFlags.OVERWRITE, null, null);
            } finally {
                clean_dir (workdir);
            }
        }

        private static string? extract_xml_attr (string tag, string attr_name) {
            string pat = attr_name + "=\"";
            int idx = tag.index_of (pat);
            if (idx < 0) return null;
            int start = idx + pat.length;
            int end = tag.index_of_char ('"', start);
            if (end < 0) return null;
            return tag.substring (start, end - start);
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
            string cleaned = val.replace ("cm", "").replace ("in", "").replace ("pt", "").strip ();
            double d = 0.0;
            return double.try_parse (cleaned, out d) ? d : fallback;
        }

        private static string ext_from_name (string path) {
            string lower = path.down ();
            if (lower.has_suffix (".jpg") || lower.has_suffix (".jpeg")) return "jpg";
            if (lower.has_suffix (".webp")) return "webp";
            if (lower.has_suffix (".svg")) return "svg";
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
