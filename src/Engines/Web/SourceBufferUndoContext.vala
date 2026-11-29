/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

using Belfalas.Services;

namespace Belfalas.Engines.Web {

    public class SourceBufferUndoContext : GLib.Object, IUndoContext {
        private GtkSource.Buffer? _buffer = null;
        private ulong undo_handler_id = 0;
        private ulong redo_handler_id = 0;

        public GtkSource.Buffer? buffer {
            get { return _buffer; }
            set {
                if (_buffer == value) return;
                disconnect_buffer ();
                _buffer = value;
                if (_buffer != null) {
                    undo_handler_id = _buffer.notify["can-undo"].connect (() => {
                        changed ();
                    });
                    redo_handler_id = _buffer.notify["can-redo"].connect (() => {
                        changed ();
                    });
                }
                changed ();
            }
        }

        public bool can_undo {
            get { return _buffer != null && _buffer.can_undo; }
        }

        public bool can_redo {
            get { return _buffer != null && _buffer.can_redo; }
        }

        public string? undo_label {
            get { return can_undo ? "Undo Typing" : null; }
        }

        public string? redo_label {
            get { return can_redo ? "Redo Typing" : null; }
        }

        public void undo () {
            if (_buffer != null && _buffer.can_undo) {
                _buffer.undo ();
            }
        }

        public void redo () {
            if (_buffer != null && _buffer.can_redo) {
                _buffer.redo ();
            }
        }

        private void disconnect_buffer () {
            if (_buffer != null) {
                if (undo_handler_id != 0) {
                    _buffer.disconnect (undo_handler_id);
                    undo_handler_id = 0;
                }
                if (redo_handler_id != 0) {
                    _buffer.disconnect (redo_handler_id);
                    redo_handler_id = 0;
                }
            }
        }

        public override void dispose () {
            disconnect_buffer ();
            _buffer = null;
            base.dispose ();
        }
    }
}
