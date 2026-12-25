# SPDX-FileCopyrightText: 2026 Antonio De Gaetano <antux912012@users.noreply.github.com>
# SPDX-License-Identifier: GPL-3.0-or-later
{
  description = "Belfalas — Native GTK4 & Libadwaita Scientific Presentation Studio";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      supportedSystems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
    in
    {
      packages = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.stdenv.mkDerivation {
            pname = "belfalas";
            version = "1.2.3";

            src = self;

            nativeBuildInputs = with pkgs; [
              meson
              ninja
              pkg-config
              vala
              gettext
              wrapGAppsHook4
              desktop-file-utils
              appstream-glib
            ];

            buildInputs = with pkgs; [
              glib
              gtk4
              libadwaita
              gtksourceview5
              webkitgtk_6_0
              libsoup_3
              json-glib
              libgee
              libarchive
              cmark-gfm
              poppler
              cairo
              pango
              gsettings-desktop-schemas
            ];

            mesonFlags = [
              "-Dbuildtype=release"
            ];

            meta = with pkgs.lib; {
              description = "Native GTK4 & Libadwaita presentation studio with Beamer, Markdown, and PowerPoint/ODP parity";
              homepage = "https://github.com/Antux912012/Belfalas";
              license = licenses.gpl3Plus;
              mainProgram = "io.github.Antux912012.Belfalas";
              platforms = platforms.linux;
            };
          };
        });

      devShells = forAllSystems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            inputsFrom = [ self.packages.${system}.default ];
            packages = with pkgs; [
              gdb
              git
            ];
          };
        });
    };
}
