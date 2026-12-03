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
            } else if (item.item_type == CanvasItemType.IMAGE) {
                builder.set_member_name ("asset_id");
                builder.add_string_value (item.asset_id);
                builder.set_member_name ("fit_mode");
                builder.add_string_value (item.fit_mode.to_string_id ());
                builder.set_member_name ("border_radius");
                builder.add_int_value (item.border_radius);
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
                if (iobj.has_member ("x")) item.x = iobj.get_double_member ("x");
                if (iobj.has_member ("y")) item.y = iobj.get_double_member ("y");
                if (iobj.has_member ("width")) item.width = Math.fmax (40.0, iobj.get_double_member ("width"));
                if (iobj.has_member ("height")) item.height = Math.fmax (40.0, iobj.get_double_member ("height"));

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
                        item.x += PASTE_OFFSET;
                        item.y += PASTE_OFFSET;

                        if (item.item_type == CanvasItemType.IMAGE &&
                            (item.asset_id == "" || assets.get_by_id (item.asset_id) == null) &&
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

            if (formats.contain_mime_type ("image/png")) {
                var png_bytes = yield read_mime_bytes_async (clipboard, "image/png");
                if (png_bytes != null) {
                    var entry = assets.add_bytes (png_bytes, "png", "image/png");
                    if (entry != null) {
                        var item = new CanvasItemModel (CanvasItemType.IMAGE);
                        item.asset_id = entry.id;
                        item.x = 120.0;
                        item.y = 120.0;
                        item.width = 400.0;
                        item.height = 300.0;

                        try {
                            var tex = Gdk.Texture.from_bytes (png_bytes);
                            int tw = tex.get_width ();
                            int th = tex.get_height ();
                            if (tw > 0 && th > 0) {
                                double scale = Math.fmin (480.0 / (double) tw, 1.0);
                                item.width = Math.fmax (40.0, (double) tw * scale);
                                item.height = Math.fmax (40.0, (double) th * scale);
                            }
                        } catch (GLib.Error e) {
                            // Keep default dimensions.
                        }

                        history.push_and_execute (new AddItemCommand (slide, item));
                        return true;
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
