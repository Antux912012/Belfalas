/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */

namespace Belfalas.Services {

    public errordomain StorageError {
        INVALID_ARCHIVE,
        SECURITY_VIOLATION,
        SIZE_LIMIT_EXCEEDED,
        UNSUPPORTED_VERSION,
        IO_FAILED
    }

    public interface IProjectStorage : GLib.Object {
        public abstract Belfalas.Models.Presentation load (GLib.File file) throws GLib.Error;
        public abstract void save (Belfalas.Models.Presentation presentation, GLib.File target_file) throws GLib.Error;
    }
}
