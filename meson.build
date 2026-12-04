project (
    'io.github.Antux912012.Belfalas',
    'vala', 'c',
    version: '1.0.9',
    license: 'GPL-3.0-or-later',
    meson_version: '>= 0.59.0',
    default_options: [
        'warning_level=2',
        'c_std=gnu11',
    ]
)

gnome = import ('gnome')
i18n = import ('i18n')

app_id = 'io.github.Antux912012.Belfalas'
gettext_package = app_id

cc = meson.get_compiler ('c')
valac = meson.get_compiler ('vala')

vapi_dir = join_paths (meson.project_source_root (), 'vapi')
add_project_arguments ('--vapidir=' + vapi_dir, language: 'vala')
add_project_arguments ('-DGETTEXT_PACKAGE="' + gettext_package + '"', language: 'c')

# Core dependencies
glib_dep = dependency ('glib-2.0', version: '>= 2.76')
gobject_dep = dependency ('gobject-2.0', version: '>= 2.76')
gio_dep = dependency ('gio-2.0', version: '>= 2.76')
gee_dep = dependency ('gee-0.8')
json_glib_dep = dependency ('json-glib-1.0')
soup_dep = dependency ('libsoup-3.0')
archive_dep = dependency ('libarchive')
cmark_gfm_dep = cc.find_library ('cmark-gfm')
cmark_gfm_ext_dep = cc.find_library ('cmark-gfm-extensions')
cmark_gfm_vapi = valac.find_library ('cmark-gfm', dirs: vapi_dir)
posix_dep = valac.find_library ('posix')
m_dep = cc.find_library ('m', required: false)

# UI dependencies
gtk_dep = dependency ('gtk4', version: '>= 4.14')
adw_dep = dependency ('libadwaita-1', version: '>= 1.5')
gtksource_dep = dependency ('gtksourceview-5')
webkit_dep = dependency ('webkitgtk-6.0')
poppler_dep = dependency ('poppler-glib')
cairo_dep = dependency ('cairo')
pango_dep = dependency ('pango')
pangocairo_dep = dependency ('pangocairo')

subdir ('data')
subdir ('src')
subdir ('po')

gnome.post_install (
    glib_compile_schemas: true,
    gtk_update_icon_cache: true,
    update_desktop_database: true,
)
