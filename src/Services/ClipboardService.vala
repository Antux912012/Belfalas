/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Models;

namespace Belfalas.Services {

    public class ClipboardService : GLib.Object {
        public const string MIME_BELFALAS_ITEM = "application/x-belfalas-item";
        private const double PASTE_OFFSET = 24.0;

        private static Gdk.Clipboard? get_clipboard () {
            var display = Gdk.Display.get_default ();
            if (display == null) {
                return null;
            }
            return display.get_clipboard ();
        }

        public static string serialize_item (CanvasItemModel item) {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("id");
            builder.add_string_value (item.id);
            builder.set_member_name ("build_step");
            builder.add_int_value (item.build_step);
            builder.set_member_name ("build_animation");
            builder.add_int_value ((int) item.build_animation);
            builder.set_member_name ("build_duration_ms");
            builder.add_int_value (item.build_duration_ms);
            builder.set_member_name ("rotation_deg");
            builder.add_double_value (item.rotation_deg);
            builder.set_member_name ("type");
            builder.add_string_value (item.item_type.to_string_id ());
            builder.set_member_name ("x");
            builder.add_double_value (item.x);
            builder.set_member_name ("y");
            builder.add_double_value (item.y);
            builder.set_member_name ("width");
            builder.add_double_value (item.width);
            builder.set_member_name ("height");
            builder.add_double_value (item.height);
            builder.set_member_name ("stroke_color");
            builder.add_string_value (item.stroke_color);
            builder.set_member_name ("stroke_width");
            builder.add_double_value (item.stroke_width);
            builder.set_member_name ("shape_kind");
            builder.add_string_value (item.shape_kind);

            if (item.item_type == CanvasItemType.TEXT) {
                builder.set_member_name ("text");
                builder.add_string_value (item.text);
                builder.set_member_name ("font_family");
                builder.add_string_value (item.font_family);
                builder.set_member_name ("font_size");
                builder.add_int_value (item.font_size);
                builder.set_member_name ("font_style");
                builder.add_string_value (item.font_style);
                builder.set_member_name ("color");
                builder.add_string_value (item.color);
                builder.set_member_name ("justification");
                builder.add_int_value (item.justification);
                builder.set_member_name ("vertical_align");
                builder.add_int_value (item.vertical_align);
            } else if (item.item_type == CanvasItemType.SHAPE) {
                builder.set_member_name ("background_color");
                builder.add_string_value (item.background_color);
                builder.set_member_name ("border_radius");
                builder.add_int_value (item.border_radius);
            } else if (item.item_type == CanvasItemType.IMAGE || item.item_type == CanvasItemType.AUDIO || item.item_type == CanvasItemType.VIDEO) {
                builder.set_member_name ("asset_id");
                builder.add_string_value (item.asset_id);
                builder.set_member_name ("fit_mode");
                builder.add_string_value (item.fit_mode.to_string_id ());
                builder.set_member_name ("border_radius");
                builder.add_int_value (item.border_radius);
            } else if (item.item_type == CanvasItemType.EQUATION) {
                builder.set_member_name ("latex_source");
                builder.add_string_value (item.latex_source);
                builder.set_member_name ("color");
                builder.add_string_value (item.color);
                builder.set_member_name ("font_size");
                builder.add_int_value (item.font_size);
            } else if (item.item_type == CanvasItemType.TABLE) {
                builder.set_member_name ("table_json");
                builder.add_string_value (item.table_json);
            } else if (item.item_type == CanvasItemType.CHART) {
                builder.set_member_name ("chart_json");
                builder.add_string_value (item.chart_json);
            } else if (item.item_type == CanvasItemType.GROUP) {
                builder.set_member_name ("children");
                builder.begin_array ();
                foreach (var child in item.children) {
                    var cp = new Json.Parser ();
                    try {
                        cp.load_from_data (serialize_item (child), -1);
                        if (cp.get_root () != null) {
                            builder.add_value (cp.get_root ());
                        }
                    } catch (GLib.Error e) {}
                }
                builder.end_array ();
            }

            builder.end_object ();

            var gen = new Json.Generator ();
            gen.set_root (builder.get_root ());
            return gen.to_data (null);
        }

        public static CanvasItemModel? deserialize_item (string json, ssize_t len = -1) {
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (json, len);
                var root = parser.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                    return null;
                }
                var iobj = root.get_object ();
                var type = CanvasItemType.from_string_id (
                    iobj.has_member ("type") ? iobj.get_string_member ("type") : "text"
                );
                var item = new CanvasItemModel (type);
                if (iobj.has_member ("build_step")) item.build_step = ((int) iobj.get_int_member ("build_step")).clamp (0, 20);
                if (iobj.has_member ("build_animation")) item.build_animation = (BuildAnimation) ((int) iobj.get_int_member ("build_animation")).clamp (0, 5);
                if (iobj.has_member ("build_duration_ms")) item.build_duration_ms = ((int) iobj.get_int_member ("build_duration_ms")).clamp (50, 5000);
                if (iobj.has_member ("rotation_deg")) item.rotation_deg = iobj.get_double_member ("rotation_deg");
                if (iobj.has_member ("x")) item.x = iobj.get_double_member ("x");
                if (iobj.has_member ("y")) item.y = iobj.get_double_member ("y");
                if (iobj.has_member ("width")) item.width = Math.fmax (4.0, iobj.get_double_member ("width"));
                if (iobj.has_member ("height")) item.height = Math.fmax (4.0, iobj.get_double_member ("height"));
                if (iobj.has_member ("stroke_color")) item.stroke_color = iobj.get_string_member ("stroke_color");
                if (iobj.has_member ("stroke_width")) item.stroke_width = Math.fmax (0.0, iobj.get_double_member ("stroke_width"));
                if (iobj.has_member ("shape_kind")) item.shape_kind = iobj.get_string_member ("shape_kind");

                if (iobj.has_member ("text")) item.text = iobj.get_string_member ("text");
                if (iobj.has_member ("font_family")) item.font_family = iobj.get_string_member ("font_family");
                if (iobj.has_member ("font_size")) item.font_size = ((int) iobj.get_int_member ("font_size")).clamp (4, 500);
                if (iobj.has_member ("font_style")) item.font_style = iobj.get_string_member ("font_style");
                if (iobj.has_member ("color")) item.color = iobj.get_string_member ("color");
                if (iobj.has_member ("justification")) item.justification = ((int) iobj.get_int_member ("justification")).clamp (0, 3);
                if (iobj.has_member ("vertical_align")) item.vertical_align = ((int) iobj.get_int_member ("vertical_align")).clamp (0, 2);

                if (iobj.has_member ("background_color")) item.background_color = iobj.get_string_member ("background_color");
                if (iobj.has_member ("border_radius")) item.border_radius = ((int) iobj.get_int_member ("border_radius")).clamp (0, 50);

                if (iobj.has_member ("asset_id")) item.asset_id = iobj.get_string_member ("asset_id");
                if (iobj.has_member ("fit_mode")) item.fit_mode = ImageFitMode.from_string_id (iobj.get_string_member ("fit_mode"));
                if (iobj.has_member ("latex_source")) item.latex_source = iobj.get_string_member ("latex_source");
                if (iobj.has_member ("table_json")) item.table_json = iobj.get_string_member ("table_json");
                if (iobj.has_member ("chart_json")) item.chart_json = iobj.get_string_member ("chart_json");
                if (iobj.has_member ("children") && iobj.get_member ("children").get_node_type () == Json.NodeType.ARRAY) {
                    var arr = iobj.get_array_member ("children");
                    for (uint i = 0; i < arr.get_length (); i++) {
                        var gen = new Json.Generator ();
                        gen.set_root (arr.get_element (i));
                        var child = deserialize_item (gen.to_data (null), -1);
                        if (child != null) item.children.add (child);
                    }
                }

                return item;
            } catch (GLib.Error e) {
                return null;
            }
        }

        public void copy_item (CanvasItemModel item, AssetStore assets) {
            var clipboard = get_clipboard ();
            if (clipboard == null) {
                return;
            }

            var providers = new Gee.ArrayList<Gdk.ContentProvider> ();
            string json = serialize_item (item);
            providers.add (new Gdk.ContentProvider.for_bytes (MIME_BELFALAS_ITEM, new GLib.Bytes (json.data)));

            if (item.item_type == CanvasItemType.TEXT && item.text.length > 0) {
                var text_bytes = new GLib.Bytes (item.text.data);
                providers.add (new Gdk.ContentProvider.for_bytes ("text/plain;charset=utf-8", text_bytes));
                providers.add (new Gdk.ContentProvider.for_bytes ("text/plain", text_bytes));
            } else if (item.item_type == CanvasItemType.IMAGE && item.asset_id.length > 0) {
                var entry = assets.get_by_id (item.asset_id);
                if (entry == null) {
                    entry = assets.get_by_filename (item.asset_id);
                }
                if (entry != null) {
                    if (entry.mime_type == "image/png") {
                        providers.add (new Gdk.ContentProvider.for_bytes ("image/png", entry.data));
                    } else {
                        try {
                            var tex = Gdk.Texture.from_bytes (entry.data);
                            providers.add (new Gdk.ContentProvider.for_bytes ("image/png", tex.save_to_png_bytes ()));
                        } catch (GLib.Error e) {
                            // Ignore PNG conversion failure; JSON payload is still available.
                        }
                    }
                }
            }

            var union = new Gdk.ContentProvider.union (providers.to_array ());
            clipboard.set_content (union);
        }

        public async bool paste_into_slide (SlideModel slide, AssetStore assets, HistoryManager history) {
            var clipboard = get_clipboard ();
            if (clipboard == null) {
                return false;
            }

            var formats = clipboard.get_formats ();

            if (formats.contain_mime_type (MIME_BELFALAS_ITEM)) {
                var bytes = yield read_mime_bytes_async (clipboard, MIME_BELFALAS_ITEM);
                if (bytes != null) {
                    unowned uint8[] raw = bytes.get_data ();
                    string json = ((string) raw).ndup (raw.length);
                    var item = deserialize_item (json, (ssize_t) json.length);
                    if (item != null) {
                        double max_x = AspectRatio.RATIO_16_9.max_x ();
                        double min_x = AspectRatio.RATIO_16_9.min_x ();
                        item.x = (item.x + PASTE_OFFSET).clamp (min_x, Math.fmax (min_x, max_x - item.width));
                        item.y = (item.y + PASTE_OFFSET).clamp (0.0, Math.fmax (0.0, 1500.0 - item.height));

                        if (item.item_type == CanvasItemType.IMAGE &&
                            (item.asset_id == "" || (assets.get_by_id (item.asset_id) == null && assets.get_by_filename (item.asset_id) == null)) &&
                            formats.contain_mime_type ("image/png")) {
                            var png_bytes = yield read_mime_bytes_async (clipboard, "image/png");
                            if (png_bytes != null) {
                                var entry = assets.add_bytes (png_bytes, "png", "image/png");
                                if (entry != null) {
                                    item.asset_id = entry.id;
                                }
                            }
                        }

                        history.push_and_execute (new AddItemCommand (slide, item));
                        return true;
                    }
                }
            }

            string[,] image_mimes = {
                { "image/png", "png" },
                { "image/jpeg", "jpg" },
                { "image/webp", "webp" },
                { "image/svg+xml", "svg" }
            };
            for (int i = 0; i < image_mimes.length[0]; i++) {
                string mime = image_mimes[i, 0];
                string ext = image_mimes[i, 1];
                if (formats.contain_mime_type (mime)) {
                    var img_bytes = yield read_mime_bytes_async (clipboard, mime);
                    if (img_bytes != null && add_image_bytes_to_slide (slide, assets, history, img_bytes, ext, mime)) {
                        return true;
                    }
                }
            }

            if (formats.contain_mime_type ("text/uri-list")) {
                var uri_bytes = yield read_mime_bytes_async (clipboard, "text/uri-list");
                if (uri_bytes != null) {
                    unowned uint8[] raw = uri_bytes.get_data ();
                    string uri_text = ((string) raw).ndup (raw.length);
                    foreach (string line in uri_text.split ("\n")) {
                        string uri = line.strip ();
                        if (uri.length == 0 || uri.has_prefix ("#")) continue;
                        var file = GLib.File.new_for_uri (uri);
                        string basename = file.get_basename () ?? "";
                        string low = basename.down ();
                        if (!low.has_suffix (".png") && !low.has_suffix (".jpg") && !low.has_suffix (".jpeg")
                            && !low.has_suffix (".webp") && !low.has_suffix (".gif") && !low.has_suffix (".svg")) {
                            continue;
                        }
                        try {
                            uint8[] contents;
                            yield file.load_contents_async (null, out contents, null);
                            var img_bytes = new GLib.Bytes (contents);
                            string ext = "png";
                            int dot = basename.last_index_of_char ('.');
                            if (dot >= 0 && dot + 1 < basename.length) {
                                ext = basename.substring (dot + 1);
                            }
                            string mime = AssetStore.guess_mime_type (basename);
                            if (add_image_bytes_to_slide (slide, assets, history, img_bytes, ext, mime)) {
                                return true;
                            }
                        } catch (GLib.Error e) {
                            // Try next URI if this file cannot be read.
                        }
                    }
                }
            }

            if (formats.contain_mime_type ("text/plain;charset=utf-8") ||
                formats.contain_mime_type ("text/plain") ||
                formats.contain_gtype (typeof (string))) {
                try {
                    string? text = yield clipboard.read_text_async (null);
                    if (text != null && text.length > 0) {
                        var item = new CanvasItemModel (CanvasItemType.TEXT);
                        item.text = text;
                        item.x = 120.0;
                        item.y = 120.0;
                        item.width = 480.0;
                        item.height = 120.0;
                        history.push_and_execute (new AddItemCommand (slide, item));
                        return true;
                    }
                } catch (GLib.Error e) {
                    return false;
                }
            }

            return false;
        }

        private bool add_image_bytes_to_slide (
            SlideModel slide,
            AssetStore assets,
            HistoryManager history,
            GLib.Bytes img_bytes,
            string ext,
            string mime
        ) {
            var entry = assets.add_bytes (img_bytes, ext, mime);
            if (entry == null) {
                return false;
            }

            var item = new CanvasItemModel (CanvasItemType.IMAGE);
            item.asset_id = entry.id;
            item.x = 120.0;
            item.y = 120.0;
            item.width = 400.0;
            item.height = 300.0;

            try {
                var tex = Gdk.Texture.from_bytes (img_bytes);
                int tw = tex.get_width ();
                int th = tex.get_height ();
                if (tw > 0 && th > 0) {
                    double scale = Math.fmin (Math.fmin (480.0 / (double) tw, 480.0 / (double) th), 1.0);
                    item.width = Math.fmax (40.0, (double) tw * scale).clamp (40.0, 1500.0);
                    item.height = Math.fmax (40.0, (double) th * scale).clamp (40.0, 1380.0);
                }
            } catch (GLib.Error e) {
                // Keep default dimensions.
            }

            item.x = item.x.clamp (0.0, Math.fmax (0.0, 1500.0 - item.width));
            item.y = item.y.clamp (0.0, Math.fmax (0.0, 1500.0 - item.height));

            history.push_and_execute (new AddItemCommand (slide, item));
            return true;
        }

        private async GLib.Bytes? read_mime_bytes_async (Gdk.Clipboard clipboard, string mime_type) {
            try {
                string out_mime;
                var stream = yield clipboard.read_async ({ mime_type }, GLib.Priority.DEFAULT, null, out out_mime);
                if (stream == null) {
                    return null;
                }

                var ba = new GLib.ByteArray ();
                uint8[] buf = new uint8[8192];
                while (true) {
                    ssize_t n = yield stream.read_async (buf, GLib.Priority.DEFAULT, null);
                    if (n <= 0) {
                        break;
                    }
                    ba.append (buf[0:n]);
                }
                yield stream.close_async (GLib.Priority.DEFAULT, null);
                return GLib.ByteArray.free_to_bytes ((owned) ba);
            } catch (GLib.Error e) {
                return null;
            }
        }
    }
}
