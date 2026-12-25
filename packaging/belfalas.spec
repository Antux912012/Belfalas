Name:           belfalas
Version:        1.2.4
Release:        1%{?dist}
Summary:        Modern GTK4 and Libadwaita presentation studio

License:        GPL-3.0-or-later
URL:            https://github.com/Antux912012/Belfalas
Source0:        https://github.com/Antux912012/Belfalas/archive/refs/tags/v%{version}.tar.gz#/belfalas-%{version}.tar.gz
Source1:        https://github.com/github/cmark-gfm/archive/refs/tags/0.29.0.gfm.13.tar.gz#/cmark-gfm-0.29.0.gfm.13.tar.gz

BuildRequires:  gcc
BuildRequires:  gcc-c++
BuildRequires:  cmake
BuildRequires:  meson >= 0.59.0
BuildRequires:  ninja-build
BuildRequires:  vala >= 0.56
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  pkgconfig(gtk4) >= 4.18
BuildRequires:  pkgconfig(libadwaita-1) >= 1.8
BuildRequires:  pkgconfig(gtksourceview-5)
BuildRequires:  pkgconfig(webkitgtk-6.0)
BuildRequires:  pkgconfig(poppler-glib)
BuildRequires:  pkgconfig(libarchive)
BuildRequires:  pkgconfig(gee-0.8)
BuildRequires:  pkgconfig(json-glib-1.0)
BuildRequires:  pkgconfig(libsoup-3.0)
BuildRequires:  pkgconfig(cairo)
BuildRequires:  pkgconfig(pango)
BuildRequires:  pkgconfig(pangocairo)

Requires:       hicolor-icon-theme
Recommends:     texlive-scheme-basic
Recommends:     texlive-pgf

%description
Belfalas is a fast, native GTK4 and Libadwaita presentation studio supporting
three authoring engines: a direct-manipulation visual canvas with Slide Masters
and 60/120Hz GSK transitions, a Markdown and CSS deck engine with offline math
and Mermaid diagrams, and a LaTeX Beamer PDF engine with BibTeX/Biber support.

%prep
%autosetup -n %{name}-%{version} -a 1

%build
mkdir -p cmark-gfm-build cmark-gfm-install
cmake -S cmark-gfm-0.29.0.gfm.13 -B cmark-gfm-build \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMARK_TESTS=OFF \
    -DCMARK_SHARED=OFF \
    -DCMARK_STATIC=ON \
    -DCMAKE_INSTALL_PREFIX=%{_builddir}/%{name}-%{version}/cmark-gfm-install
cmake --build cmark-gfm-build %{?_smp_mflags}
cmake --install cmark-gfm-build

export LIBRARY_PATH="%{_builddir}/%{name}-%{version}/cmark-gfm-install/lib64:%{_builddir}/%{name}-%{version}/cmark-gfm-install/lib:${LIBRARY_PATH:-}"
export C_INCLUDE_PATH="%{_builddir}/%{name}-%{version}/cmark-gfm-install/include:${C_INCLUDE_PATH:-}"
export CFLAGS="%{optflags} -I%{_builddir}/%{name}-%{version}/cmark-gfm-install/include"
export LDFLAGS="%{build_ldflags} -L%{_builddir}/%{name}-%{version}/cmark-gfm-install/lib64 -L%{_builddir}/%{name}-%{version}/cmark-gfm-install/lib"

%meson
%meson_build

%install
%meson_install

%check
desktop-file-validate %{buildroot}%{_datadir}/applications/io.github.Antux912012.Belfalas.desktop

%files
%license COPYING
%doc README.md
%{_bindir}/io.github.Antux912012.Belfalas
%{_datadir}/applications/io.github.Antux912012.Belfalas.desktop
%{_datadir}/metainfo/io.github.Antux912012.Belfalas.metainfo.xml
%{_datadir}/glib-2.0/schemas/io.github.Antux912012.Belfalas.gschema.xml
%{_datadir}/mime/packages/io.github.Antux912012.Belfalas.mime.xml
%{_datadir}/icons/hicolor/*/apps/io.github.Antux912012.Belfalas*
%{_datadir}/belfalas/

%changelog
* Fri Dec 25 2026 Antonio De Gaetano <antux912012@users.noreply.github.com> - 1.2.4-1
- Legal compliance docs, Belfalas on Web plan, Flatpak release workflow

* Fri Dec 25 2026 Antonio De Gaetano <antux912012@users.noreply.github.com> - 1.2.3-1
- Add WEBKIT_DISABLE_DMABUF_RENDERER=1 guard for Snap and refresh packages

* Thu Dec 24 2026 Antonio De Gaetano <antux912012@users.noreply.github.com> - 1.2.2-1
- GNOME 51 / Python 3.14 runtime migration and version harmonization

* Wed Dec 23 2026 Antonio De Gaetano <antux912012@users.noreply.github.com> - 1.2.1-1
- Deep code review fixes, PowerPoint/ODP parity, Beamer helpers, and Snapcraft cleanup

* Sat Dec 05 2026 Antonio De Gaetano <antux912012@users.noreply.github.com> - 1.2.0-1
- Belfalas 1.2.0: Slide Masters, GSK pipeline, Magic Move & Cube Rotate, BibTeX/handouts, Command Palette, docked Elrond AI, Slide Sorter, and updated icon
